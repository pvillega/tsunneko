import Foundation
import GRDB
import TaskPriorityCore

/// One earned tier in the permanent ledger.
public struct AchievementAward: Hashable, Sendable {
  public var badgeID: String
  /// 1 for the first threshold.
  public var tier: Int
  public var threshold: Int
  /// When the crossing event happened. Never the install, migration or discovery time.
  public var earnedAt: Date
  /// The crossing event's UTC offset, when it was recorded, for showing its local date.
  public var utcOffset: Int?
  /// The crossing event, such as `history:<uuid>`.
  public var evidence: String
  /// The rule that awarded it, such as `inbox-zero@1`.
  public var rule: String
  /// When this build first found it.
  public var discoveredAt: Date
  /// Earned before achievements were on (first launch, or while they were off).
  public var backfill: Bool
  /// Spoken by the guide, or silenced by turning achievements off.
  public var announced: Bool

  public var badge: AchievementBadge? { AchievementCatalog.badge(badgeID) }

  /// The local day it was earned on: its own offset, else `timeZone`.
  public func day(in timeZone: TimeZone) -> LocalDay {
    LocalDay(earnedAt, utcOffset: utcOffset, timeZone: timeZone)
  }

  init(row: Row) {
    badgeID = row["badgeId"]
    tier = row["tier"]
    threshold = row["threshold"]
    earnedAt = row["earnedAt"]
    utcOffset = row["utcOffset"]
    evidence = row["evidence"]
    rule = row["rule"]
    discoveredAt = row["discoveredAt"]
    backfill = row["backfill"]
    announced = row["announced"]
  }
}

extension AchievementAward {
  /// The stable ID of this tier, the badge's ID and its tier as in the art (`first-light-t2`),
  /// so each tier is announced once and a later tier isn't taken for an earlier one.
  public var tierID: String { "\(badgeID)-t\(tier)" }

  /// The top tier of a badge with several: the gold rim. Rare enough for the guide's adoration.
  public var isTopTier: Bool {
    guard let thresholds = badge?.thresholds, thresholds.count > 1 else { return false }
    return tier == thresholds.count
  }

  /// The history row of the action that earned it, from `history:<id>` evidence: for a Done,
  /// its completion ID. Nil for a ritual, a check-in or a goal's creation.
  public var actionID: UUID? {
    let prefix = "history:"
    guard evidence.hasPrefix(prefix) else { return nil }
    return UUID(uuidString: String(evidence.dropFirst(prefix.count)))
  }

  /// Earned by finishing a ritual, checking in on a goal or closing one: actions the guide
  /// already reacts to, so that reaction is the action's one chance to speak.
  var actionHasItsOwnReaction: Bool {
    evidence.hasPrefix("ritualLog:") || evidence.hasPrefix("goalCheckIn:")
      || badgeID == "graceful-exit" || badgeID == "achieved"
  }

  /// What the guide announces of the awards one evaluation found, hidden surprises first, and
  /// the action they all came from. Backfilled and already announced awards stay silent, and so
  /// does a visible badge's ordinary tier earned by an action with its own reaction; a top tier
  /// or a surprise is announced anyway. The action is named only when every announced award
  /// shares the same `history:<id>`, so a Done and the unlock it earned count as one bubble.
  public static func announcement(_ awards: [AchievementAward]) -> (
    awards: [AchievementAward], earnedBy: UUID?
  ) {
    let spoken = awards.filter {
      !$0.backfill && !$0.announced
        && ($0.isTopTier || $0.badge?.isHidden == true || !$0.actionHasItsOwnReaction)
    }
    let ordered =
      spoken.filter { $0.badge?.isHidden == true }
      + spoken.filter {
        $0.badge?.isHidden != true
      }
    let actions = Set(spoken.map(\.actionID))
    return (ordered, actions.count == 1 ? actions.first! : nil)
  }
}

/// A badge as the gallery shows it: earned tiers with their dates, the count now and the next
/// threshold. Hidden badges appear only once earned.
public struct AchievementStatus: Hashable, Sendable {
  public var badge: AchievementBadge
  /// Earned tiers, lowest first.
  public var earned: [AchievementAward]
  /// The count now. It can be below an earned threshold after a reopen; the tier stays.
  public var count: Int
  /// The next threshold to reach, or nil when every tier is earned.
  public var next: Int?
  /// Where reliable evidence for this badge starts; nil before there is any.
  public var coverageStart: Date?
}

extension Store {
  /// The tables whose commits can earn something. The ledger isn't one, so awarding never
  /// wakes the evaluator again.
  static let achievementSources = ["history", "ritualLog", "goalCheckIn", "goal"]

  /// Replays the whole log and updates the ledger in one transaction: inserts each tier the first
  /// time it is reached, and moves an earned tier's date earlier when a late record shows it was
  /// reached sooner. Never revokes a tier or moves its date later. Returns the new awards.
  @discardableResult
  public func evaluateAchievements(calendar: StatsCalendar, now: Date) throws
    -> [AchievementAward]
  {
    try writer.write { db in
      var liveSince = try Date.fetchOne(
        db, sql: "SELECT value FROM statMeta WHERE key = 'achievementsLiveSince'")
      if liveSince == nil {
        liveSince = now
        try db.execute(
          sql: "INSERT OR REPLACE INTO statMeta (key, value) VALUES ('achievementsLiveSince', ?)",
          arguments: [now])
      }
      let evaluation = AchievementEvaluator(calendar: calendar)
        .evaluate(try Self.achievementEvents(db))
      var added: [AchievementAward] = []
      for crossing in evaluation.crossings {
        // The evaluator only reaches badges the catalogue lists.
        let badge = AchievementCatalog.badge(crossing.badgeID)!
        let stored = try Date.fetchOne(
          db, sql: "SELECT earnedAt FROM achievementAward WHERE badgeId = ? AND tier = ?",
          arguments: [crossing.badgeID, crossing.tier])
        if let stored {
          guard crossing.at < stored else { continue }
          try db.execute(
            sql: """
              UPDATE achievementAward SET earnedAt = ?, utcOffset = ?, evidence = ?, rule = ?
              WHERE badgeId = ? AND tier = ?
              """,
            arguments: [
              crossing.at, crossing.utcOffset, crossing.evidence, badge.rule, crossing.badgeID,
              crossing.tier,
            ])
          continue
        }
        try db.execute(
          sql: """
            INSERT INTO achievementAward (badgeId, tier, threshold, earnedAt, utcOffset, evidence,
              rule, discoveredAt, backfill, announced)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 0)
            """,
          arguments: [
            crossing.badgeID, crossing.tier, crossing.threshold, crossing.at, crossing.utcOffset,
            crossing.evidence, badge.rule, now, crossing.at < liveSince!,
          ])
        added.append(
          AchievementAward(
            row: try Row.fetchOne(
              db, sql: "SELECT * FROM achievementAward WHERE badgeId = ? AND tier = ?",
              arguments: [crossing.badgeID, crossing.tier])!))
      }
      return added.sorted {
        ($0.earnedAt, $0.badgeID, $0.tier) < ($1.earnedAt, $1.badgeID, $1.tier)
      }
    }
  }

  /// Every earned tier, oldest first.
  public func achievementAwards() throws -> [AchievementAward] {
    try writer.read { db in
      try Row.fetchAll(
        db, sql: "SELECT * FROM achievementAward ORDER BY earnedAt, badgeId, tier"
      ).map(AchievementAward.init(row:))
    }
  }

  /// Awards the guide hasn't spoken yet, oldest first.
  public func pendingAchievementAnnouncements() throws -> [AchievementAward] {
    try achievementAwards().filter { !$0.announced }
  }

  public func markAchievementsAnnounced(_ awards: [AchievementAward]) throws {
    try writer.write { db in
      for award in awards {
        try db.execute(
          sql: "UPDATE achievementAward SET announced = 1 WHERE badgeId = ? AND tier = ?",
          arguments: [award.badgeID, award.tier])
      }
    }
  }

  /// Turning achievements off: pending speech is dropped and anything found after turning them
  /// back on counts as backfill until then. Earned awards and their dates stay.
  public func pauseAchievements() throws {
    try writer.write { db in
      try db.execute(sql: "UPDATE achievementAward SET announced = 1")
      try db.execute(sql: "DELETE FROM statMeta WHERE key = 'achievementsLiveSince'")
    }
  }

  /// The gallery: every visible badge and each hidden one already earned, in catalogue order.
  public func achievementStatuses(calendar: StatsCalendar) throws -> [AchievementStatus] {
    try writer.read { db in
      let evaluation = AchievementEvaluator(calendar: calendar)
        .evaluate(try Self.achievementEvents(db))
      let awards = Dictionary(
        grouping: try Row.fetchAll(db, sql: "SELECT * FROM achievementAward ORDER BY tier")
          .map(AchievementAward.init(row:)), by: \.badgeID)
      let logStart = try Date.fetchOne(
        db,
        sql: """
          SELECT MIN(at) FROM (SELECT MIN(at) AS at FROM history UNION ALL
            SELECT MIN(at) FROM ritualLog UNION ALL SELECT MIN(at) FROM goalCheckIn UNION ALL
            SELECT MIN(createdAt) FROM goal)
          """)
      func meta(_ key: String) throws -> Date? {
        try Date.fetchOne(db, sql: "SELECT value FROM statMeta WHERE key = ?", arguments: [key])
      }
      // A row with an offset is what a local-time badge counts, so counting cannot start after
      // the first one. Only data recorded at a frozen earlier clock (the sample) has such rows
      // before `newEventsSince`, which a new database stamps with the real date.
      let firstOffset = try Date.fetchOne(
        db,
        sql: """
          SELECT MIN(at) FROM (
            SELECT MIN(at) AS at FROM history WHERE utcOffset IS NOT NULL UNION ALL
            SELECT MIN(at) FROM ritualLog WHERE utcOffset IS NOT NULL UNION ALL
            SELECT MIN(at) FROM goalCheckIn WHERE utcOffset IS NOT NULL)
          """)
      let starts: [AchievementCoverage: Date?] = [
        .log: logStart,
        .localTime: try meta("newEventsSince").map {
          let start = max($0, logStart ?? $0)
          return firstOffset.map { min(start, $0) } ?? start
        },
        .evidence: try meta("evidenceSince"),
      ]
      return AchievementCatalog.all.compactMap { badge in
        let earned = awards[badge.id] ?? []
        if badge.isHidden && earned.isEmpty { return nil }
        let tiers = Set(earned.map(\.tier))
        let next = badge.thresholds.enumerated().first { !tiers.contains($0.offset + 1) }?.element
        return AchievementStatus(
          badge: badge, earned: earned, count: evaluation.progress[badge.id] ?? 0, next: next,
          coverageStart: starts[badge.coverage] ?? nil)
      }
    }
  }

  /// The log as the evaluator reads it, oldest first; rows at the same instant keep their order.
  static func achievementEvents(_ db: Database) throws -> [AchievementEvent] {
    var events: [AchievementEvent] = []
    func transition(_ detail: String?) -> (from: String, to: String)? {
      let parts = (detail ?? "").components(separatedBy: " → ")
      return parts.count == 2 ? (parts[0], parts[1]) : nil
    }
    for row in try Row.fetchAll(
      db,
      sql: """
        SELECT h.id, h.taskId, h.projectId, h.goalId, h.kind, h.at, h.utcOffset, h.detail,
          h.timeUnknown, h.occurrence, c.id AS causeId, c.at AS causeAt,
          c.utcOffset AS causeOffset
        FROM history h LEFT JOIN history c ON c.id = h.causeId
        WHERE h.kind IN ('done', 'dropped', 'reopened', 'statusChanged', 'swapped',
          'inboxCleared', 'projectRecovered', 'projectStatus', 'goalStatus')
        ORDER BY h.at, h.rowid
        """)
    {
      guard let stored = HistoryRecord.Kind(rawValue: row["kind"]) else { continue }
      let id: UUID = row["id"]
      let detail: String? = row["detail"]
      var at: Date = row["at"]
      var offset: Int? = row["utcOffset"]
      var evidence = "history:\(id.uuidString)"
      let kind: AchievementEvent.Kind
      switch stored {
      case .done:
        kind = .done(
          occurrence: row["occurrence"], timeKnown: !((row["timeUnknown"] as Bool?) ?? false))
      case .dropped:
        let prefix = "merged into "
        if let detail, detail.hasPrefix(prefix),
          let keep = UUID(uuidString: String(detail.dropFirst(prefix.count)))
        {
          kind = .merged(into: keep)
        } else {
          kind = .dropped
        }
      case .reopened:
        kind = .reopened
      case .statusChanged:
        guard let (from, to) = transition(detail),
          let old = TaskItem.Status(rawValue: from), let new = TaskItem.Status(rawValue: to)
        else { continue }
        // Before v6 a reopen was logged as a status change out of done or dropped.
        kind = old == .done || old == .dropped ? .reopened : .statusChanged(from: old, to: new)
      case .swapped:
        kind = .swapped
      case .inboxCleared:
        kind = .inboxCleared
      case .projectRecovered:
        // Earned when the work happened, not when a later sync noticed.
        guard let cause = row["causeId"] as UUID? else { continue }
        at = row["causeAt"]
        offset = row["causeOffset"]
        evidence = "history:\(cause.uuidString)"
        kind = .projectRecovered
      case .projectStatus:
        guard let status = transition(detail).flatMap({ Project.Status(rawValue: $0.to) })
        else { continue }
        kind = .projectStatus(to: status)
      case .goalStatus:
        guard let status = transition(detail).flatMap({ Goal.Status(rawValue: $0.to) })
        else { continue }
        kind = .goalStatus(to: status)
      default:
        continue
      }
      events.append(
        AchievementEvent(
          kind, evidence: evidence, at: at, utcOffset: offset, taskID: row["taskId"],
          projectID: row["projectId"], goalID: row["goalId"]))
    }
    for row in try Row.fetchAll(
      db,
      sql: """
        SELECT id, kind, outcome, at, utcOffset FROM ritualLog
        WHERE outcome IN ('done', 'skipped') ORDER BY at, rowid
        """)
    {
      guard let ritual = Ritual.Kind(rawValue: row["kind"]) else { continue }
      events.append(
        AchievementEvent(
          row["outcome"] as String == "done" ? .ritualDone(ritual) : .ritualSkipped(ritual),
          evidence: "ritualLog:\((row["id"] as UUID).uuidString)", at: row["at"],
          utcOffset: row["utcOffset"]))
    }
    for row in try Row.fetchAll(
      db, sql: "SELECT id, goalId, note, at, utcOffset FROM goalCheckIn ORDER BY at, rowid")
    {
      let note: String = row["note"]
      events.append(
        AchievementEvent(
          .checkIn(hasNote: !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty),
          evidence: "goalCheckIn:\((row["id"] as UUID).uuidString)", at: row["at"],
          utcOffset: row["utcOffset"], goalID: row["goalId"]))
    }
    // Every goal ever saved, archived and deleted ones too. Its offset is known only when its
    // creation was logged.
    for row in try Row.fetchAll(
      db,
      sql: """
        SELECT g.id, g.createdAt,
          (SELECT h.utcOffset FROM history h WHERE h.kind = 'goalCreated' AND h.goalId = g.id
            AND h.at = g.createdAt LIMIT 1) AS utcOffset
        FROM goal g ORDER BY g.createdAt, g.rowid
        """)
    {
      let id: UUID = row["id"]
      events.append(
        AchievementEvent(
          .goalCreated, evidence: "goal:\(id.uuidString)", at: row["createdAt"],
          utcOffset: row["utcOffset"], goalID: id))
    }
    return events
  }
}

/// Wakes the evaluator after each commit that touches the log, as GRDB reports it. Bursts are
/// coalesced into one evaluation off the writer queue. Starting replays the whole log, so work
/// missed while stopped, after a relaunch or after a catalogue change is recovered.
public final class AchievementMonitor: @unchecked Sendable {
  let store: Store
  let calendar: @Sendable () -> StatsCalendar
  let clock: @Sendable () -> Date
  let onUnlock: @Sendable ([AchievementAward]) -> Void
  let onError: @Sendable (any Error) -> Void
  private let queue = DispatchQueue(label: "TaskPriority.achievements")
  private let lock = NSLock()
  private var scheduled = false
  private var cancellable: AnyDatabaseCancellable?

  /// `onUnlock` runs on the monitor's queue with every tier one evaluation found, oldest first.
  public init(
    store: Store, calendar: @escaping @Sendable () -> StatsCalendar,
    clock: @escaping @Sendable () -> Date = { Date() },
    onError: @escaping @Sendable (any Error) -> Void = { _ in },
    onUnlock: @escaping @Sendable ([AchievementAward]) -> Void
  ) {
    self.store = store
    self.calendar = calendar
    self.clock = clock
    self.onError = onError
    self.onUnlock = onUnlock
  }

  public var isRunning: Bool { lock.withLock { cancellable != nil } }

  /// Starts observing and replays the log once.
  public func start() {
    lock.withLock {
      guard cancellable == nil else { return }
      let observation = DatabaseRegionObservation(
        tracking: Store.achievementSources.map { Table($0) })
      cancellable = observation.start(
        in: store.writer, onError: { [onError] in onError($0) },
        onChange: { [weak self] _ in self?.schedule() })
    }
    schedule()
  }

  /// Stops evaluating. Earned awards stay.
  public func stop() {
    lock.withLock {
      cancellable?.cancel()
      cancellable = nil
    }
  }

  /// Evaluates again, such as after the first weekday or the Annual Review date changed.
  public func refresh() { schedule() }

  /// Blocks until every evaluation scheduled so far has finished.
  public func waitUntilIdle() { queue.sync {} }

  private func schedule() {
    let first = lock.withLock {
      guard cancellable != nil, !scheduled else { return false }
      scheduled = true
      return true
    }
    guard first else { return }
    queue.async { [self] in
      lock.withLock { scheduled = false }
      guard isRunning else { return }
      do {
        let added = try store.evaluateAchievements(calendar: calendar(), now: clock())
        if !added.isEmpty { onUnlock(added) }
      } catch {
        onError(error)
      }
    }
  }
}
