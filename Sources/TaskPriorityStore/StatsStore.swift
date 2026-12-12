import Foundation
import GRDB
import TaskPriorityCore

/// How the owner's settings shape stats periods.
public struct StatsConfig: Sendable {
  public var calendar: StatsCalendar
  /// For rows written before offsets were recorded, and for samples and calendar marks.
  public var timeZone: TimeZone

  /// Bump when a metric's computation changes, so the cache rebuilds on the next read.
  public static let version = 1

  public init(calendar: StatsCalendar, timeZone: TimeZone) {
    self.calendar = calendar
    self.timeZone = timeZone
  }

  var fingerprint: String { "v\(Self.version) \(calendar.fingerprint)" }

  func day(_ date: Date, offset: Int? = nil) -> LocalDay {
    LocalDay(date, utcOffset: offset, timeZone: timeZone)
  }

  func start(of day: LocalDay) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return day.start(in: calendar)
  }
}

/// One period's numbers, and what they are compared with, for the Stats page and MCP.
public struct StatsReport: Sendable {
  public var period: StatPeriod
  /// The days counted so far: the whole period once it has ended.
  public var current: ClosedRange<LocalDay>
  /// The same point in the previous period, or the whole previous period once this one ended.
  public var previous: ClosedRange<LocalDay>
  public var finished: Bool
  /// "All" values by metric id; nil means no data.
  public var values: [String: Double?]
  /// Values for `previous`; nil when that window has no data or only part of it does.
  public var previousValues: [String: Double?]
  /// The first day any stats data exists, or nil when there is none yet.
  public var dataStart: LocalDay?

  public func value(_ metric: String) -> Double? { values[metric] ?? nil }
  public func previousValue(_ metric: String) -> Double? { previousValues[metric] ?? nil }
}

// MARK: Reading

extension Store {
  /// Pass calendar time off as full holidays alongside any days off stored in the app.
  /// A half holiday still has working hours, so it counts.
  public func streaks(
    config: StatsConfig, now: Date, workDays: Set<Int>, holidays: [Holiday]
  ) throws -> [Streak] {
    let today = config.day(now)
    return try writer.read { db in
      // Backfilled captures can predate both logs. A reopen cancels the credit,
      // but doesn't move the date we started recording completions.
      let start = try Row.fetchOne(
        db,
        sql: """
          SELECT at, utcOffset FROM history WHERE kind = 'done'
          UNION ALL SELECT at, utcOffset FROM ritualLog ORDER BY at LIMIT 1
          """
      ).map { config.day($0["at"], offset: $0["utcOffset"]) }
      var kept: [StreakKind: Set<LocalDay>] = [:]
      var paused = Set(holidays.filter { !$0.isHalf }.map { config.day($0.day) })
      if let start, start <= today {
        let input = try Self.input(db, config, range: start...today)
        for event in input.events {
          if event.kind == .done {
            kept[.taskDone, default: []].insert(event.day)
          } else if event.kind == .ritualDone, let tag = event.tag,
            let kind = StreakKind(rawValue: tag)
          {
            kept[kind, default: []].insert(event.day)
          }
        }
        for ordinal in start.ordinal...today.ordinal {
          let day = LocalDay(ordinal: ordinal)
          if !workDays.contains(day.weekday) || input.daysOff[day] == 1 { paused.insert(day) }
        }
      }
      return StreakKind.allCases.map {
        StreakEngine.compute(
          $0, kept: kept[$0] ?? [], paused: paused, calendar: config.calendar,
          dataStart: start, today: today)
      }
    }
  }

  /// Brings the cache up to date. Rebuilds everything when the stats version, the first weekday
  /// or the Annual Review date changed; otherwise recomputes the periods around changed rows and
  /// adds the days up to today. Call before reading buckets.
  public func refreshStats(_ config: StatsConfig, now: Date) throws {
    try writer.write { db in
      let today = config.day(now)
      let rebuild = try Self.meta(db, "fingerprint") != config.fingerprint
      var days = Set<LocalDay>()
      if rebuild {
        try db.execute(sql: "DELETE FROM statBucket")
        if let start = try Self.dataStart(db, config).values.min() {
          days = Set(
            (start.ordinal...max(start.ordinal, today.ordinal)).map(LocalDay.init(ordinal:)))
        }
      } else {
        for row in try Row.fetchAll(db, sql: "SELECT at, day FROM statDirty") {
          if let at = row["at"] as Date? {
            let day = config.day(at)
            // The row's own UTC offset may put it on a neighbouring day.
            days.formUnion([day.adding(days: -1), day, day.adding(days: 1)])
          } else if let text = row["day"] as String?, let day = LocalDay(iso: text) {
            days.insert(day)
          }
        }
        if let built = try Self.meta(db, "builtThrough").flatMap(LocalDay.init(iso:)), built < today
        {
          days.formUnion((built.ordinal + 1...today.ordinal).map(LocalDay.init(ordinal:)))
        } else if try Self.meta(db, "builtThrough") == nil {
          days.insert(today)
        }
      }
      try db.execute(sql: "DELETE FROM statDirty")
      try Self.recompute(db, config, days: days)
      try Self.setMeta(db, "fingerprint", config.fingerprint)
      try Self.setMeta(db, "builtThrough", today.iso)
    }
  }

  /// One period's values from the cache, after `refreshStats`.
  public func statValues(_ period: StatPeriod) throws -> [StatValue] {
    try writer.read { db in
      try Row.fetchAll(
        db,
        sql: """
          SELECT metric, groupKind, groupId, value, partial FROM statBucket
          WHERE period = ? AND start = ?
          """, arguments: [period.kind.rawValue, period.start.iso]
      ).map(Self.value)
    }
  }

  /// Values for any range of days, computed from the log rather than read from the cache, for
  /// comparison windows that move every day.
  public func statValues(range: ClosedRange<LocalDay>, config: StatsConfig) throws -> [StatValue] {
    try writer.read { db in
      StatsEngine.compute(try Self.input(db, config, range: range), range: range)
    }
  }

  /// The period of `kind` that is `offset` periods from the current one (0 now, -1 the one
  /// before), with its comparison. Refreshes the cache first.
  public func statsReport(
    _ kind: StatPeriodKind, offset: Int = 0, config: StatsConfig, now: Date
  ) throws -> StatsReport {
    try refreshStats(config, now: now)
    let today = config.day(now)
    var period = config.calendar.period(kind, containing: today)
    for _ in 0..<max(0, -offset) { period = config.calendar.previous(period) }
    let windows = config.calendar.comparison(for: period, today: today)
    let values = try statValues(period).filter { $0.group == .all }
    let previous = try statValues(range: windows.previous, config: config).filter {
      $0.group == .all
    }
    let start = try writer.read { try Self.dataStart($0, config).values.min() }
    return StatsReport(
      period: period, current: windows.current, previous: windows.previous,
      finished: today > period.end,
      values: Dictionary(values.map { ($0.metric, $0.value) }) { first, _ in first },
      previousValues: Dictionary(previous.map { ($0.metric, $0.partial ? nil : $0.value) }) {
        first, _ in first
      },
      dataStart: start)
  }

  /// Every cached period and metric as CSV, in the format the design promises to keep: columns
  /// are only ever added at the end, and metric ids are never renamed or reused.
  public func statsCSV(config: StatsConfig, now: Date) throws -> String {
    try refreshStats(config, now: now)
    let today = config.day(now)
    return try writer.read { db in
      var names: [Data: String] = [:]
      for table in ["area", "project", "goal"] {
        for row in try Row.fetchAll(db, sql: "SELECT id, name FROM \(table)") {
          names[row["id"]] = row["name"]
        }
      }
      let order = Dictionary(
        StatMetric.all.enumerated().map { ($0.element.id, $0.offset) }
      ) { first, _ in first }
      let kinds = Dictionary(
        StatPeriodKind.allCases.enumerated().map { ($0.element.rawValue, $0.offset) }
      ) { a, _ in a }
      let groups = Dictionary(
        StatGroupKind.allCases.enumerated().map { ($0.element.rawValue, $0.offset) }
      ) { a, _ in a }
      let rows = try Row.fetchAll(db, sql: "SELECT * FROM statBucket").sorted { lhs, rhs in
        let l: (Int, String, Int, Int, String) = (
          kinds[lhs["period"]] ?? 9, lhs["start"], order[lhs["metric"]] ?? 999,
          groups[lhs["groupKind"]] ?? 9, (lhs["groupId"] as Data).base64EncodedString()
        )
        let r: (Int, String, Int, Int, String) = (
          kinds[rhs["period"]] ?? 9, rhs["start"], order[rhs["metric"]] ?? 999,
          groups[rhs["groupKind"]] ?? 9, (rhs["groupId"] as Data).base64EncodedString()
        )
        return l < r
      }
      var lines = ["period,start,end,metric,group,group_id,group_name,value,unit,partial"]
      for row in rows {
        guard let kind = StatPeriodKind(rawValue: row["period"]),
          let start = LocalDay(iso: row["start"])
        else { continue }
        let period = config.calendar.period(kind, containing: start)
        let metric: String = row["metric"]
        let groupID: Data = row["groupId"]
        let id = UUID.fromDatabaseValue(groupID.databaseValue)
        let value: Double? = row["value"]
        let partial = (row["partial"] as Bool) || period.end >= today
        lines.append(
          [
            kind.rawValue, period.start.iso, period.end.iso, metric, row["groupKind"],
            id?.uuidString ?? "", names[groupID] ?? "", value.map(Self.csvNumber) ?? "",
            StatMetric.named(metric)?.unit.rawValue ?? "", partial ? "true" : "false",
          ].map(Self.csvField).joined(separator: ","))
      }
      // A byte-order mark so Excel reads accents in names; CRLF line ends (RFC 4180).
      return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }
  }

  static func csvNumber(_ value: Double) -> String {
    value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
  }

  static func csvField(_ text: String) -> String {
    guard text.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else {
      return text
    }
    return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
  }

  // MARK: Cache internals

  static func meta(_ db: Database, _ key: String) throws -> String? {
    try String.fetchOne(db, sql: "SELECT value FROM statMeta WHERE key = ?", arguments: [key])
  }

  static func setMeta(_ db: Database, _ key: String, _ value: String) throws {
    try db.execute(
      sql: "INSERT OR REPLACE INTO statMeta (key, value) VALUES (?, ?)", arguments: [key, value])
  }

  static func value(_ row: Row) -> StatValue {
    let groupID: Data = row["groupId"]
    return StatValue(
      metric: row["metric"], group: StatGroupKind(rawValue: row["groupKind"]) ?? .all,
      groupID: UUID.fromDatabaseValue(groupID.databaseValue),
      value: row["value"], partial: row["partial"])
  }

  /// Recomputes every period that contains one of `days`, from one load of the log.
  static func recompute(_ db: Database, _ config: StatsConfig, days: Set<LocalDay>) throws {
    guard !days.isEmpty else { return }
    var periods = Set<StatPeriod>()
    for day in days {
      for kind in StatPeriodKind.allCases {
        periods.insert(config.calendar.period(kind, containing: day))
      }
    }
    let range = periods.map(\.start).min()!...periods.map(\.end).max()!
    let input = try input(db, config, range: range)
    for period in periods {
      try db.execute(
        sql: "DELETE FROM statBucket WHERE period = ? AND start = ?",
        arguments: [period.kind.rawValue, period.start.iso])
      for value in StatsEngine.compute(input, range: period.range) {
        try db.execute(
          sql: """
            INSERT INTO statBucket (period, start, metric, groupKind, groupId, value, partial)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """,
          arguments: [
            period.kind.rawValue, period.start.iso, value.metric, value.group.rawValue,
            value.groupID.map { withUnsafeBytes(of: $0.uuid) { Data($0) } } ?? Data(),
            value.value, value.partial,
          ])
      }
    }
  }

  /// Where each source's data starts.
  static func dataStart(_ db: Database, _ config: StatsConfig) throws -> [StatMetric.Source:
    LocalDay]
  {
    var result: [StatMetric.Source: LocalDay] = [:]
    if let row = try Row.fetchOne(
      db, sql: "SELECT at, utcOffset FROM history ORDER BY at LIMIT 1")
    {
      result[.log] = config.day(row["at"], offset: row["utcOffset"])
      if let since = try Date.fetchOne(
        db, sql: "SELECT value FROM statMeta WHERE key = 'newEventsSince'")
      {
        result[.newEvents] = max(config.day(since), result[.log]!)
      }
    }
    for (source, metric) in [
      (StatMetric.Source.samples, StatMetric.inboxSample),
      (.calendar, StatMetric.commitmentsSample),
    ] {
      if let text = try String.fetchOne(
        db, sql: "SELECT MIN(day) FROM statSample WHERE metric = ?", arguments: [metric]),
        let day = LocalDay(iso: text)
      {
        result[source] = day
      }
    }
    return result
  }

  /// History rows whose done or drop was undone by a later reopen of the same task.
  static func cancelled(_ db: Database) throws -> Set<UUID> {
    var open: [UUID: [UUID]] = [:]
    var cancelled = Set<UUID>()
    for row in try Row.fetchAll(
      db,
      sql: """
        SELECT id, taskId, kind FROM history
        WHERE taskId IS NOT NULL AND kind IN ('done', 'dropped', 'reopened') ORDER BY at
        """)
    {
      let task: UUID = row["taskId"]
      if row["kind"] as String == "reopened" {
        if let last = open[task]?.popLast() { cancelled.insert(last) }
      } else {
        open[task, default: []].append(row["id"])
      }
    }
    return cancelled
  }

  /// Everything stats need for `range`, read in one transaction.
  static func input(_ db: Database, _ config: StatsConfig, range: ClosedRange<LocalDay>) throws
    -> StatsInput
  {
    // A day and a half of margin either side covers every UTC offset; rows are then kept by
    // their own local day.
    let from = config.start(of: range.lowerBound).addingTimeInterval(-36 * 3600)
    let to = config.start(of: range.upperBound.adding(days: 1)).addingTimeInterval(36 * 3600)
    let cancelled = try cancelled(db)
    var events: [StatEvent] = []
    func add(_ event: StatEvent) { if range.contains(event.day) { events.append(event) } }

    for row in try Row.fetchAll(
      db,
      sql: """
        SELECT h.id, h.taskId, h.projectId, h.areaId, h.goalId, h.kind, h.at, h.utcOffset,
          h.detail, t.createdAt AS taskCreatedAt
        FROM history h LEFT JOIN task t ON t.id = h.taskId
        WHERE h.at >= ? AND h.at < ?
        """, arguments: [from, to])
    {
      guard let stored = HistoryRecord.Kind(rawValue: row["kind"]) else { continue }
      let detail: String? = row["detail"]
      let kind: StatEvent.Kind
      switch stored {
      case .done: kind = .done
      case .dropped: kind = detail?.hasPrefix("merged into") == true ? .merged : .dropped
      case .snoozed: kind = .snoozed
      case .captured: kind = .captured
      case .clarified: kind = .clarified
      case .swapped: kind = .swapped
      case .pickShown: kind = .pickShown
      case .planned: kind = .planned
      case .deadlineMissed: kind = .deadlineMissed
      case .appointmentMissed: kind = .appointmentMissed
      case .projectStarving: kind = .projectStarving
      case .projectRecovered: kind = .projectRecovered
      case .worked, .statusChanged, .reopened: continue
      }
      if kind == .done || kind == .dropped, cancelled.contains(row["id"]) { continue }
      let at: Date = row["at"]
      add(
        StatEvent(
          kind, day: config.day(at, offset: row["utcOffset"]), at: at, taskID: row["taskId"],
          projectID: row["projectId"], areaID: row["areaId"], goalID: row["goalId"],
          tag: kind == .pickShown ? detail : nil,
          taskCreatedAt: kind == .done || kind == .clarified ? row["taskCreatedAt"] : nil))
    }
    for row in try Row.fetchAll(
      db, sql: "SELECT kind, outcome, at, utcOffset FROM ritualLog WHERE at >= ? AND at < ?",
      arguments: [from, to])
    {
      let at: Date = row["at"]
      let kind: StatEvent.Kind =
        switch RitualLogRecord.Outcome(rawValue: row["outcome"]) {
        case .done: .ritualDone
        case .skipped: .ritualSkipped
        case .expired: .ritualExpired
        case nil: .ritualDone
        }
      add(StatEvent(kind, day: config.day(at, offset: row["utcOffset"]), at: at, tag: row["kind"]))
    }
    for row in try Row.fetchAll(
      db, sql: "SELECT goalId, rating, at, utcOffset FROM goalCheckIn WHERE at >= ? AND at < ?",
      arguments: [from, to])
    {
      let at: Date = row["at"]
      add(
        StatEvent(
          .checkIn, day: config.day(at, offset: row["utcOffset"]), at: at, goalID: row["goalId"],
          tag: row["rating"]))
    }
    for row in try Row.fetchAll(
      db,
      sql: """
        SELECT id, areaId, status, closedAt FROM goal
        WHERE deletedAt IS NULL AND closedAt >= ? AND closedAt < ?
        """, arguments: [from, to])
    {
      let at: Date = row["closedAt"]
      let kind: StatEvent.Kind? =
        switch Goal.Status(rawValue: row["status"]) {
        case .achieved: .goalAchieved
        case .dropped: .goalDropped
        default: nil
        }
      if let kind {
        add(StatEvent(kind, day: config.day(at), at: at, areaID: row["areaId"], goalID: row["id"]))
      }
    }
    for row in try Row.fetchAll(
      db,
      sql:
        "SELECT occurrenceDate, mark FROM occurrenceMark WHERE occurrenceDate >= ? AND occurrenceDate < ?",
      arguments: [from, to])
    {
      let at: Date = row["occurrenceDate"]
      add(
        StatEvent(
          row["mark"] as String == OccurrenceMark.skipped.rawValue
            ? .occurrenceSkipped : .occurrenceDone, day: config.day(at), at: at))
    }
    var daysOff: [LocalDay: Double] = [:]
    for row in try Row.fetchAll(
      db, sql: "SELECT day, isHalf FROM holiday WHERE day >= ? AND day < ?",
      arguments: [from, to])
    {
      let day = config.day(row["day"])
      if range.contains(day) { daysOff[day] = (row["isHalf"] as Bool) ? 0.5 : 1 }
    }
    let samples = try Row.fetchAll(
      db, sql: "SELECT day, metric, value FROM statSample WHERE day >= ? AND day <= ?",
      arguments: [range.lowerBound.iso, range.upperBound.iso]
    ).compactMap { row in
      LocalDay(iso: row["day"]).map {
        StatSample(day: $0, metric: row["metric"], value: row["value"])
      }
    }
    return StatsInput(
      events: events, samples: samples, daysOff: daysOff, dataStart: try dataStart(db, config))
  }
}

// MARK: Recording

extension Store {
  /// What the app detects on each sync, from the engine's view of now: missed deadlines and
  /// appointments, projects that start or stop starving, rituals left to expire, and today's
  /// inbox size. Each is logged once, at the time it happened, in one transaction.
  public func recordStatsTick(
    context: EngineContext, rituals: [Ritual], inboxCount: Int, config: StatsConfig
  ) throws {
    let now = context.now
    let view = context.nowView()
    let starving = Set(context.starvingProjects.map(\.id))
    try writer.write { db in
      func logged(_ kind: HistoryRecord.Kind, task: UUID, detail: String) throws -> Bool {
        try Bool.fetchOne(
          db,
          sql: "SELECT EXISTS (SELECT 1 FROM history WHERE kind = ? AND taskId = ? AND detail = ?)",
          arguments: [kind.rawValue, task, detail]) ?? false
      }
      let stamp = ISO8601DateFormatter()
      for task in view.missed {
        guard let time = task.time else { continue }
        let detail = stamp.string(from: time)
        if try !logged(.appointmentMissed, task: task.id, detail: detail) {
          try HistoryRecord(
            taskId: task.id, projectId: task.projectID, kind: .appointmentMissed, at: time,
            detail: detail
          ).insertWithFacts(db)
        }
      }
      let open: Set<TaskItem.Status> = [.inbox, .next, .waiting]
      for task in context.tasks where open.contains(task.status) {
        guard let deadline = task.deadline, deadline < now else { continue }
        let detail = stamp.string(from: deadline)
        if try !logged(.deadlineMissed, task: task.id, detail: detail) {
          try HistoryRecord(
            taskId: task.id, projectId: task.projectID, kind: .deadlineMissed, at: deadline,
            detail: detail
          ).insertWithFacts(db)
        }
      }

      // Starving starts and stops, against the last state the log recorded for each project.
      var wasStarving = Set<UUID>()
      for row in try Row.fetchAll(
        db,
        sql: """
          SELECT projectId, kind FROM history
          WHERE kind IN ('projectStarving', 'projectRecovered') ORDER BY at
          """)
      {
        let project: UUID = row["projectId"]
        if row["kind"] as String == "projectStarving" {
          wasStarving.insert(project)
        } else {
          wasStarving.remove(project)
        }
      }
      for project in starving.subtracting(wasStarving).sorted(by: { $0.uuidString < $1.uuidString })
      {
        try HistoryRecord(taskId: nil, projectId: project, kind: .projectStarving, at: now)
          .insertWithFacts(db)
      }
      for project in wasStarving.subtracting(starving).sorted(by: { $0.uuidString < $1.uuidString })
      {
        try HistoryRecord(taskId: nil, projectId: project, kind: .projectRecovered, at: now)
          .insertWithFacts(db)
      }

      // Rituals whose banner expired with nothing done, since stats shipped.
      let since =
        try Date.fetchOne(db, sql: "SELECT value FROM statMeta WHERE key = 'newEventsSince'") ?? now
      for ritual in rituals {
        var before = now
        for _ in 0..<32 {
          guard let trigger = ritual.lastTrigger(before: before, calendar: context.calendar),
            trigger >= since
          else { break }
          before = trigger.addingTimeInterval(-1)
          let expiry = trigger.addingTimeInterval(ritual.expiryHours * 3600)
          guard expiry <= now else { continue }
          let acted =
            try Bool.fetchOne(
              db,
              sql: """
                SELECT EXISTS (SELECT 1 FROM ritualLog WHERE kind = ? AND
                  ((trigger >= ? AND trigger <= ?) OR (at >= ? AND at <= ?)))
                """,
              arguments: [
                ritual.kind.rawValue, trigger.addingTimeInterval(-1), trigger.addingTimeInterval(1),
                trigger, expiry,
              ]) ?? false
          if !acted {
            try RitualLogRecord(kind: ritual.kind, trigger: trigger, outcome: .expired, at: expiry)
              .insert(db)
          }
        }
      }

      try Self.sample(
        db, day: config.day(now), metric: StatMetric.inboxSample, Double(inboxCount), at: now)
    }
  }

  /// Records the task Now shows, once a day per task, with why it was picked.
  public func recordPickShown(_ decision: NowDecision, at now: Date, config: StatsConfig) throws {
    guard case .task(let pick) = decision else { return }
    let reason =
      switch pick.reason {
      case .cueDue: "cueDue"
      case .starving: "starving"
      case .planOrder: "planOrder"
      }
    try writer.write { db in
      let dayStart = config.start(of: config.day(now))
      let seen =
        try Bool.fetchOne(
          db,
          sql:
            "SELECT EXISTS (SELECT 1 FROM history WHERE kind = 'pickShown' AND taskId = ? AND at >= ?)",
          arguments: [pick.task.id, dayStart]) ?? false
      if !seen {
        try HistoryRecord(
          taskId: pick.task.id, projectId: pick.task.projectID, kind: .pickShown, at: now,
          detail: reason
        ).insertWithFacts(db)
      }
    }
  }

  /// Records the day's plan when Daily planning is done; tasks already planned today are skipped.
  public func recordPlan(_ taskIDs: [UUID], at now: Date, config: StatsConfig) throws {
    try writer.write { db in
      let dayStart = config.start(of: config.day(now))
      for id in taskIDs {
        let planned =
          try Bool.fetchOne(
            db,
            sql:
              "SELECT EXISTS (SELECT 1 FROM history WHERE kind = 'planned' AND taskId = ? AND at >= ?)",
            arguments: [id, dayStart]) ?? false
        guard !planned else { continue }
        let project = try UUID.fetchOne(
          db, sql: "SELECT projectId FROM task WHERE id = ?", arguments: [id])
        try HistoryRecord(taskId: id, projectId: project, kind: .planned, at: now)
          .insertWithFacts(db)
      }
    }
  }

  /// The calendar's load on a day that has ended: commitments and their minutes.
  public func recordCalendarDay(_ day: LocalDay, commitments: Int, minutes: Int, at now: Date)
    throws
  {
    try writer.write { db in
      try Self.sample(
        db, day: day, metric: StatMetric.commitmentsSample, Double(commitments), at: now)
      try Self.sample(
        db, day: day, metric: StatMetric.commitmentMinutesSample, Double(minutes), at: now)
    }
  }

  /// The last day whose calendar load is recorded.
  public func calendarSampledThrough() throws -> LocalDay? {
    try writer.read { db in
      try String.fetchOne(
        db, sql: "SELECT MAX(day) FROM statSample WHERE metric = ?",
        arguments: [StatMetric.commitmentsSample]
      ).flatMap(LocalDay.init(iso:))
    }
  }

  /// The first day of the event log, where calendar sampling starts.
  public func statsLogStart(_ config: StatsConfig) throws -> LocalDay? {
    try writer.read { try Self.dataStart($0, config)[.log] }
  }

  /// Writes a sample only when it changed, so unchanged ticks don't mark periods for recompute.
  static func sample(_ db: Database, day: LocalDay, metric: String, _ value: Double, at now: Date)
    throws
  {
    let current = try Double.fetchOne(
      db, sql: "SELECT value FROM statSample WHERE day = ? AND metric = ?",
      arguments: [day.iso, metric])
    guard current != value else { return }
    try db.execute(
      sql: """
        INSERT INTO statSample (day, metric, value, takenAt) VALUES (?, ?, ?, ?)
        ON CONFLICT (day, metric) DO UPDATE SET value = excluded.value, takenAt = excluded.takenAt
        """, arguments: [day.iso, metric, value, now])
  }
}
