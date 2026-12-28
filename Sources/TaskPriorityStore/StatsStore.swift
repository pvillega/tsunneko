import Foundation
import GRDB
import TaskPriorityCore

/// How the owner's settings shape stats periods.
public struct StatsConfig: Sendable {
  public var calendar: StatsCalendar
  /// For rows written before offsets were recorded, and for samples and calendar marks.
  public var timeZone: TimeZone

  /// Bump when a metric's computation changes, so the cache rebuilds on the next read.
  public static let version = 4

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
  var starts: [StatMetric.Source: LocalDay]
  /// The first day any stats data exists, or nil when there is none yet.
  public var dataStart: LocalDay? { starts.values.min() }

  /// A combined measure has coverage only once all its parts are tracked.
  public func dataStart(for metrics: [String]) -> LocalDay? {
    let days = metrics.compactMap { id in StatMetric.named(id).flatMap { starts[$0.source] } }
    return days.count == metrics.count ? days.max() : nil
  }

  public struct Group: Sendable {
    public let kind: StatGroupKind
    public let id: UUID
    public let name: String?
    public let metrics: [String]
    public let values: [String: Double]
    public let previousValues: [String: Double]
  }
  public var groups: [Group] = []
  public var goalCheckIns: [GoalCheckInStrip] = []

  public func value(_ metric: String) -> Double? { values[metric] ?? nil }
  public func previousValue(_ metric: String) -> Double? { previousValues[metric] ?? nil }

  /// The parts of \"Delayed\". Its total exists only when every part has data, so a window where
  /// some parts were not recorded yet is \"no data\" instead of a smaller sum.
  public static let delayedParts = ["tasks.snoozed", "appointments.missed", "deadlines.missed"]

  public var delayed: Double? { Self.sum(Self.delayedParts.map(value)) }
  public var previousDelayed: Double? { Self.sum(Self.delayedParts.map(previousValue)) }

  static func sum(_ values: [Double?]) -> Double? {
    values.contains { $0 == nil } ? nil : values.compactMap { $0 }.reduce(0, +)
  }

  /// A share such as plan kept, from its two parts; nil without data or with nothing planned.
  public func percent(_ part: String, _ whole: String, previous: Bool = false) -> Double? {
    let get = previous ? previousValue : value
    guard let p = get(part), let w = get(whole), w > 0 else { return nil }
    return (p / w * 100).rounded()
  }

  /// What Highlights shows, most important first, at most three: done; goals achieved, or else
  /// neglected projects revisited; a change of 10 points or more in plan kept or Now picks when
  /// both windows have at least 10 tasks; and a miss. Missed deadlines always keep the last
  /// card; missed appointments get it only when the previous window had none or there is
  /// nothing to compare with.
  public var highlights: [StatHighlight] {
    var cards: [StatHighlight] = []
    if (value("tasks.done") ?? 0) > 0 { cards.append(.done) }
    if (value("goals.achieved") ?? 0) > 0 {
      cards.append(.goalsAchieved)
    } else if (value("projects.recovered") ?? 0) > 0 {
      cards.append(.projectsRecovered)
    }
    let miss: StatHighlight? = [
      (StatHighlight.deadlinesMissed, "deadlines.missed"),
      (.appointmentsMissed, "appointments.missed"),
    ].first { card, id in
      guard (value(id) ?? 0) > 0 else { return false }
      return card == .deadlinesMissed || (previousValue(id).map { $0 == 0 } ?? true)
    }?.0
    if cards.count < (miss == nil ? 3 : 2) {
      let changes: [(StatHighlight, Double)] = [
        (.planKept, "plan.kept", "plan.planned"), (.picksFinished, "picks.finished", "picks.shown"),
      ].compactMap { card, part, whole in
        guard let now = percent(part, whole), let before = percent(part, whole, previous: true),
          (value(whole) ?? 0) >= 10, (previousValue(whole) ?? 0) >= 10,
          abs(now - before) >= 10
        else { return nil }
        return (card, abs(now - before))
      }
      if let change = changes.max(by: { $0.1 < $1.1 }) { cards.append(change.0) }
    }
    if let miss { cards.append(miss) }
    return cards
  }
}

public enum StatHighlight: String, Sendable, CaseIterable {
  case done, goalsAchieved, projectsRecovered, planKept, picksFinished
  case deadlinesMissed, appointmentsMissed
}

// MARK: Reading

public struct StatsOffsetError: Error, CustomStringConvertible {
  public var description: String {
    "Offset must be between \(Store.statsOffsets.lowerBound) and 0: 0 is the current period, -1 the one before."
  }
}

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

  /// Brings the cache up to date. Rebuilds everything when the stats version, the first weekday,
  /// the Annual Review date or where a source's data starts changed (a late, backdated event can
  /// move it earlier); otherwise recomputes the periods around changed rows and adds the days up
  /// to today. Periods are computed through today only, never into the future.
  /// Set `forceRebuild` to replace every cached period even when nothing has changed.
  public func refreshStats(_ config: StatsConfig, now: Date, forceRebuild: Bool = false) throws {
    try writer.write { db in
      let today = config.day(now)
      let starts = try Self.dataStart(db, config)
      let startsKey = starts.sorted { $0.key.rawValue < $1.key.rawValue }
        .map { "\($0.key.rawValue):\($0.value.iso)" }.joined(separator: " ")
      // A cache built past today (the Mac moved to an earlier time zone) holds days that have not
      // come yet here, so it is rebuilt too.
      let built = try Self.meta(db, "builtThrough").flatMap(LocalDay.init(iso:))
      let rebuild =
        try forceRebuild || Self.meta(db, "fingerprint") != config.fingerprint
        || Self.meta(db, "dataStarts") != startsKey || built.map { $0 > today } ?? false
      var days = Set<LocalDay>()
      if rebuild {
        try db.execute(sql: "DELETE FROM statBucket")
        if let start = starts.values.min() {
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
        if let built, built < today {
          // Finish yesterday's open neglect intervals through midnight.
          days.formUnion((built.ordinal...today.ordinal).map(LocalDay.init(ordinal:)))
        } else if built == nil {
          days.insert(today)
        }
      }
      // An open episode accrues time even when there are no new history rows.
      let minute = String(Int(now.timeIntervalSince1970 / 60))
      if try Self.meta(db, "openNeglectMinute").map({ $0 != minute }) == true {
        days.insert(today)
      }
      try db.execute(sql: "DELETE FROM statDirty")
      if let start = starts.values.min() {
        try Self.recompute(
          db, config, days: days.filter { $0 >= start && $0 <= today }, today: today, now: now)
      }
      try Self.setMeta(db, "fingerprint", config.fingerprint)
      try Self.setMeta(db, "dataStarts", startsKey)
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
  /// How far back a report may go: ten years of weeks.
  public static let statsOffsets = -520...0

  public func statsReport(
    _ kind: StatPeriodKind, offset: Int = 0, config: StatsConfig, now: Date
  ) throws -> StatsReport {
    guard Self.statsOffsets.contains(offset) else { throw StatsOffsetError() }
    try refreshStats(config, now: now)
    let today = config.day(now)
    var period = config.calendar.period(kind, containing: today)
    for _ in 0..<(-offset) { period = config.calendar.previous(period) }
    let windows = config.calendar.comparison(for: period, today: today)
    let values = try statValues(period)
    let previous = try statValues(range: windows.previous, config: config)
    let starts = try writer.read { try Self.dataStart($0, config).filter { $0.value <= today } }
    var report = StatsReport(
      period: period, current: windows.current, previous: windows.previous,
      finished: today > period.end,
      values: Dictionary(
        uniqueKeysWithValues: values.filter { $0.group == .all }.map { ($0.metric, $0.value) }),
      previousValues: Dictionary(
        uniqueKeysWithValues: previous.filter { $0.group == .all }.map {
          ($0.metric, $0.partial ? nil : $0.value)
        }),
      starts: starts,
      goalCheckIns: try writer.read {
        try Self.goalCheckInStrips($0, config, range: windows.current)
      })
    let names = try writer.read(Self.groupNames)
    for kind in StatGroupKind.allCases where kind != .all {
      var metrics = ["tasks.done", "tasks.dropped"]
      if kind == .project {
        metrics += [
          "projects.starved", "projects.recovered", "projects.neglectedMinutes",
          "projects.recoveryMinutes.mean", "projects.swapped",
        ]
      }
      func grouped(_ rows: [StatValue]) -> [UUID: [String: Double]] {
        var result: [UUID: [String: Double]] = [:]
        for row in rows where row.group == kind && metrics.contains(row.metric) {
          if let id = row.groupID, let value = row.value {
            result[id, default: [:]][row.metric] = value
          }
        }
        return result
      }
      let now = grouped(values)
      let before = grouped(previous.filter { !$0.partial })
      let ids = Set(now.keys).union(before.keys)
      for id in ids.sorted(by: {
        (names[kind]?[$0] ?? "", $0.uuidString) < (names[kind]?[$1] ?? "", $1.uuidString)
      }) {
        // A recovery in another project doesn't give this one a recovery time.
        var current = now[id] ?? [:]
        var prior = before[id] ?? [:]
        for metric in metrics where metric != "projects.recoveryMinutes.mean" {
          if current[metric] == nil, report.value(metric) != nil { current[metric] = 0 }
          if prior[metric] == nil, report.previousValue(metric) != nil { prior[metric] = 0 }
        }
        report.groups.append(
          .init(
            kind: kind, id: id, name: names[kind]?[id], metrics: metrics, values: current,
            previousValues: prior))
      }
    }
    return report
  }

  private static func groupNames(_ db: Database) throws -> [StatGroupKind: [UUID: String]] {
    var names: [StatGroupKind: [UUID: String]] = [:]
    for kind in StatGroupKind.allCases where kind != .all {
      for row in try Row.fetchAll(db, sql: "SELECT id, name FROM \(kind.rawValue)") {
        names[kind, default: [:]][row["id"]] = row["name"]
      }
    }
    return names
  }

  /// Every cached period and metric as CSV, in the format the design promises to keep: columns
  /// are only ever added at the end, and metric ids are never renamed or reused. Each streak adds
  /// its run and best run at the end of every period (days for the Weekly Review excepted).
  public func statsCSV(config: StatsConfig, now: Date, streaks: [Streak] = []) throws -> String {
    try refreshStats(config, now: now)
    let today = config.day(now)
    return try writer.read { db in
      let names = try Self.groupNames(db)
      let starts = try Self.dataStart(db, config).filter { $0.value <= today }
      let order = Dictionary(
        StatMetric.all.enumerated().map { ($0.element.id, $0.offset) }
      ) { first, _ in first }
      let kinds = Dictionary(
        StatPeriodKind.allCases.enumerated().map { ($0.element.rawValue, $0.offset) }
      ) { a, _ in a }
      let groups = Dictionary(
        StatGroupKind.allCases.enumerated().map { ($0.element.rawValue, $0.offset) }
      ) { a, _ in a }
      typealias Key = (Int, String, Int, Int, String)
      var entries: [(key: Key, fields: [String])] = []
      for row in try Row.fetchAll(db, sql: "SELECT * FROM statBucket") {
        guard let kind = StatPeriodKind(rawValue: row["period"]),
          let start = LocalDay(iso: row["start"])
        else { continue }
        let period = config.calendar.period(kind, containing: start)
        let metric: String = row["metric"]
        let definition = StatMetric.named(metric)
        let groupID: Data = row["groupId"]
        let id = UUID.fromDatabaseValue(groupID.databaseValue)
        let value: Double? = row["value"]
        let partial = (row["partial"] as Bool) || period.end >= today
        entries.append(
          (
            (
              kinds[kind.rawValue] ?? 9, period.start.iso, order[metric] ?? 999,
              groups[row["groupKind"]] ?? 9, groupID.base64EncodedString()
            ),
            [
              kind.rawValue, period.start.iso, period.end.iso, metric, row["groupKind"],
              id?.uuidString ?? "",
              id.flatMap { names[StatGroupKind(rawValue: row["groupKind"]) ?? .all]?[$0] } ?? "",
              value.map(Self.csvNumber) ?? "",
              definition?.unit.rawValue ?? "", partial ? "true" : "false",
              definition.flatMap { starts[$0.source] }?.iso ?? "",
            ]
          ))
      }
      for (index, streak) in streaks.enumerated() {
        guard let start = streak.dataStart else { continue }
        for kind in StatPeriodKind.allCases where kind != .day || streak.kind != .weeklyReview {
          for period in config.calendar.periods(kind, overlapping: start...today) {
            guard let standing = streak.standing(through: min(period.end, today)) else {
              continue
            }
            let partial = period.end >= today || period.start < start
            for (offset, (metric, value)) in [
              (streak.ids.current, standing.current), (streak.ids.best, standing.best),
            ].enumerated() {
              entries.append(
                (
                  (
                    kinds[kind.rawValue] ?? 9, period.start.iso,
                    StatMetric.all.count + index * 2 + offset, 0, ""
                  ),
                  [
                    kind.rawValue, period.start.iso, period.end.iso, metric, "all", "", "",
                    String(value), streak.unit, partial ? "true" : "false", start.iso,
                  ]
                ))
            }
          }
        }
      }
      entries.sort { $0.key < $1.key }
      var lines = [
        "period,start,end,metric,group,group_id,group_name,value,unit,partial,data_start"
      ]
      for entry in entries {
        lines.append(entry.fields.map(Self.csvField).joined(separator: ","))
      }
      // A byte-order mark so Excel reads accents in names; CRLF line ends (RFC 4180).
      return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }
  }

  static func csvNumber(_ value: Double) -> String {
    value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
  }

  static func csvField(_ text: String) -> String {
    var text = text
    // A name from a shared Reminders list such as "=HYPERLINK(…)" would run as a spreadsheet
    // formula; a leading ' makes it text. Numbers, negative ones included, stay as they are.
    if let first = text.unicodeScalars.first, "=+-@\t\r".unicodeScalars.contains(first),
      Double(text) == nil
    {
      text = "'" + text
    }
    // Scalars, not Characters: Swift reads \r\n as one Character, equal to neither.
    guard text.unicodeScalars.contains(where: { ",\"\n\r".unicodeScalars.contains($0) }) else {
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
  static func recompute(
    _ db: Database, _ config: StatsConfig, days: Set<LocalDay>, today: LocalDay, now: Date
  ) throws {
    guard !days.isEmpty else { return }
    var periods = Set<StatPeriod>()
    for day in days {
      for kind in StatPeriodKind.allCases {
        periods.insert(config.calendar.period(kind, containing: day))
      }
    }
    let range = periods.map(\.start).min()!...today
    var input = try input(db, config, range: range)
    input.through = now
    var open = Set<UUID>()
    for event in input.events {
      guard let id = event.projectID else { continue }
      if event.kind == .projectStarving { open.insert(id) }
      if event.kind == .projectRecovered { open.remove(id) }
    }
    if open.isEmpty {
      try db.execute(sql: "DELETE FROM statMeta WHERE key = 'openNeglectMinute'")
    } else {
      try setMeta(db, "openNeglectMinute", String(Int(now.timeIntervalSince1970 / 60)))
    }
    for period in periods {
      try db.execute(
        sql: "DELETE FROM statBucket WHERE period = ? AND start = ?",
        arguments: [period.kind.rawValue, period.start.iso])
      // The current period counts through today: no future holidays or days.
      for value in StatsEngine.compute(input, range: period.start...min(period.end, today)) {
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
    // The log is every table events come from, not only history: a ritual or a check-in can come
    // first. Calendar marks count from the occurrences already past.
    var firsts: [LocalDay] = []
    for (sql, offset) in [
      ("SELECT at, utcOffset FROM history ORDER BY at LIMIT 1", true),
      ("SELECT at, utcOffset FROM ritualLog ORDER BY at LIMIT 1", true),
      ("SELECT at, utcOffset FROM goalCheckIn ORDER BY at LIMIT 1", true),
      (
        "SELECT closedAt AS at FROM goal WHERE closedAt IS NOT NULL AND deletedAt IS NULL ORDER BY closedAt LIMIT 1",
        false
      ),
      // A mark set later on an earlier occurrence counts on the occurrence's day.
      (
        """
        SELECT MIN(occurrenceDate, updatedAt) AS at FROM occurrenceMark
        ORDER BY MIN(occurrenceDate, updatedAt) LIMIT 1
        """,
        false
      ),
    ] {
      if let row = try Row.fetchOne(db, sql: sql) {
        firsts.append(config.day(row["at"], offset: offset ? row["utcOffset"] : nil))
      }
    }
    if let first = firsts.min() {
      result[.log] = first
      if let start = try Date.fetchOne(db, sql: "SELECT MIN(at) FROM taskStage") {
        result[.taskStages] = max(config.day(start), first)
      }
      if let since = try Date.fetchOne(
        db, sql: "SELECT value FROM statMeta WHERE key = 'newEventsSince'")
      {
        result[.newEvents] = max(config.day(since), first)
      }
      if let since = try Date.fetchOne(
        db, sql: "SELECT value FROM statMeta WHERE key = 'pickActionsSince'")
      {
        result[.pickActions] = max(config.day(since), first)
      }
      if let since = try Date.fetchOne(
        db, sql: "SELECT value FROM statMeta WHERE key = 'estimatesSince'")
      {
        result[.feedback] = max(config.day(since), first)
      }
    }
    // A completed task's current schedule cannot tell us its old appointment date.
    if let row = try Row.fetchOne(
      db,
      sql: """
        SELECT at, utcOffset FROM history WHERE appointmentOnDay IS NOT NULL ORDER BY at LIMIT 1
        """)
    {
      result[.appointmentOutcomes] = config.day(row["at"], offset: row["utcOffset"])
    }
    for (source, metric) in [
      (StatMetric.Source.samples, StatMetric.inboxSample),
      (.calendar, StatMetric.commitmentsSample),
      (.calendarDetails, StatMetric.travelSample),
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
        SELECT id, taskId, kind, detail FROM history
        WHERE taskId IS NOT NULL AND kind IN ('done', 'dropped', 'reopened', 'statusChanged')
        ORDER BY at, rowid
        """)
    {
      let task: UUID = row["taskId"]
      let kind: String = row["kind"]
      if kind == "statusChanged" {
        // Before v6 a reopen was logged as a status change out of done or dropped.
        let detail = (row["detail"] as String?) ?? ""
        let reopen = ["done → ", "dropped → "].contains { detail.hasPrefix($0) }
        if reopen, let last = open[task]?.popLast() { cancelled.insert(last) }
      } else if kind == "reopened" {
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
    // Before v6 a merge logged two drops for the duplicate at the same moment: the status change
    // and the merge. Only the merge counts.
    let merges = Set(
      try Row.fetchAll(
        db,
        sql: "SELECT taskId, at FROM history WHERE kind = 'dropped' AND detail LIKE 'merged into %'"
      ).map {
        "\((($0["taskId"] as UUID?)?.uuidString) ?? "")@\(($0["at"] as Date).timeIntervalSince1970)"
      })
    var events: [StatEvent] = []
    func add(_ event: StatEvent) {
      // A project can enter this range already starving.
      if range.contains(event.day)
        || (event.day < range.lowerBound
          && (event.kind == .projectStarving || event.kind == .projectRecovered))
      {
        events.append(event)
      }
    }

    for row in try Row.fetchAll(
      db,
      sql: """
        SELECT h.id, h.taskId, h.projectId, h.areaId, h.goalId, h.kind, h.at, h.utcOffset,
          h.actionSource, h.displacedTaskId,
          h.detail, h.estimateUnknown, h.estimateLikely, h.estimateWidth, h.feedback, h.appointmentOnDay,
          t.createdAt AS taskCreatedAt
        FROM history h LEFT JOIN task t ON t.id = h.taskId
        WHERE (h.at >= ? OR h.kind IN ('projectStarving', 'projectRecovered')) AND h.at < ?
        ORDER BY h.at, h.rowid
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
      case .statusChanged:
        guard detail == "next → inbox" else { continue }
        kind = .sentBack
      case .worked, .reopened, .weeklyPlan, .inboxCleared, .projectStatus, .goalStatus,
        .goalCreated:
        continue
      }
      if kind == .done || kind == .dropped, cancelled.contains(row["id"]) { continue }
      let at: Date = row["at"]
      if kind == .dropped,
        merges.contains(
          "\(((row["taskId"] as UUID?)?.uuidString) ?? "")@\(at.timeIntervalSince1970)")
      {
        continue
      }
      let taskID: UUID? = row["taskId"]
      let timing =
        kind == .done ? try taskID.flatMap { try Self.timing(db, task: $0, through: at) } : nil
      add(
        StatEvent(
          kind, day: config.day(at, offset: row["utcOffset"]), at: at, taskID: taskID,
          projectID: row["projectId"], areaID: row["areaId"], goalID: row["goalId"],
          tag: kind == .pickShown ? detail : nil,
          taskCreatedAt: kind == .done || kind == .clarified ? row["taskCreatedAt"] : nil,
          timing: timing,
          estimateLikely: row["estimateLikely"], estimateWidth: row["estimateWidth"],
          estimateUnknown: (row["estimateUnknown"] as Bool?) ?? false,
          feedback: (row["feedback"] as String?).flatMap(EstimateFeedback.init(rawValue:)),
          appointmentOnDay: row["appointmentOnDay"],
          actionSource: detail == "completed in Reminders"
            ? .reminders : (row["actionSource"] as String?).flatMap(ActionSource.init(rawValue:)),
          displacedTaskID: row["displacedTaskId"]))
    }
    // Before v7 a ritual moved to another time could get a second expiry for a day already
    // settled; a day with a done or skip, or an earlier expiry, keeps only that.
    var ritualDays = Set<String>()
    for row in try Row.fetchAll(
      db,
      sql: """
        SELECT kind, outcome, trigger, at, utcOffset FROM ritualLog WHERE at >= ? AND at < ?
        ORDER BY outcome = 'expired', at
        """,
      arguments: [from, to])
    {
      let at: Date = row["at"]
      let trigger: Date = row["trigger"]
      let key = "\(row["kind"] as String) \(config.day(trigger, offset: row["utcOffset"]).iso)"
      if row["outcome"] as String == "expired" && ritualDays.contains(key) { continue }
      ritualDays.insert(key)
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
    var samples = try Row.fetchAll(
      db, sql: "SELECT day, metric, value FROM statSample WHERE day >= ? AND day <= ?",
      arguments: [range.lowerBound.iso, range.upperBound.iso]
    ).compactMap { row in
      LocalDay(iso: row["day"]).map {
        StatSample(day: $0, metric: row["metric"], value: row["value"])
      }
    }
    try calendarOutcomes(db, range: range, samples: &samples, daysOff: &daysOff)
    var input = StatsInput(
      events: events, samples: samples, daysOff: daysOff,
      weeklyPlans: try weeklyPlans(db, config, range: range), dataStart: try dataStart(db, config))
    input.timeZone = config.timeZone
    return input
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
      for task in view.missed {
        guard let time = task.time else { continue }
        try Self.logMissed(db, .appointmentMissed, task: task.id, project: task.projectID, at: time)
      }
      let open: Set<TaskItem.Status> = [.inbox, .next, .waiting]
      for task in context.tasks where open.contains(task.status) {
        guard let deadline = task.deadline, deadline < now else { continue }
        try Self.logMissed(
          db, .deadlineMissed, task: task.id, project: task.projectID, at: deadline)
      }

      // Starving starts and stops, against the last state the log recorded for each project.
      var wasStarving = Set<UUID>()
      for row in try Row.fetchAll(
        db,
        sql: """
          SELECT projectId, kind FROM history
          WHERE kind IN ('projectStarving', 'projectRecovered') ORDER BY at, rowid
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
        var recovered = HistoryRecord(
          taskId: nil, projectId: project, kind: .projectRecovered, at: now)
        recovered.causeId = try Self.recoveryCause(db, project: project, context: context)
        try recovered.insertWithFacts(db)
      }

      // Rituals whose banner expired with nothing done, since stats shipped. Only expiries that
      // passed since the last tick are new; a ritual moved to another time would otherwise find
      // past triggers at the new time and log a second expiry for days already settled.
      let since =
        try Date.fetchOne(db, sql: "SELECT value FROM statMeta WHERE key = 'newEventsSince'") ?? now
      let checked =
        try Date.fetchOne(db, sql: "SELECT value FROM statMeta WHERE key = 'ritualsCheckedAt'")
        ?? since
      for ritual in rituals {
        var before = now
        // A year of daily triggers at most, so a long time away still catches up.
        for _ in 0..<400 {
          guard let trigger = ritual.lastTrigger(before: before, calendar: context.calendar),
            trigger >= since
          else { break }
          before = trigger.addingTimeInterval(-1)
          let expiry = trigger.addingTimeInterval(ritual.expiryHours * 3600)
          if expiry <= checked { break }
          guard expiry <= now else { continue }
          // One outcome per ritual and day: a done, skip or expiry already logged that day wins.
          let day = context.calendar.startOfDay(for: trigger)
          let nextDay = context.calendar.date(byAdding: .day, value: 1, to: day) ?? expiry
          let acted =
            try Bool.fetchOne(
              db,
              sql: """
                SELECT EXISTS (SELECT 1 FROM ritualLog WHERE kind = ? AND
                  ((trigger >= ? AND trigger < ?) OR (at >= ? AND at <= ?)))
                """,
              arguments: [ritual.kind.rawValue, day, nextDay, trigger, expiry]) ?? false
          if !acted {
            try RitualLogRecord(kind: ritual.kind, trigger: trigger, outcome: .expired, at: expiry)
              .insert(db)
          }
        }
      }
      try db.execute(
        sql: "INSERT OR REPLACE INTO statMeta (key, value) VALUES ('ritualsCheckedAt', ?)",
        arguments: [now])

      try Self.sample(
        db, day: config.day(now), metric: StatMetric.inboxSample, Double(inboxCount), at: now)
      let off = context.events.contains {
        context.isDayOff($0) && context.marks[$0.key] != .skipped && $0.start <= now && now < $0.end
      }
      try Self.sample(
        db, day: config.day(now), metric: "calendar.timeOffToday", off ? 1 : 0, at: now)
    }
  }

  /// The work that brought `project` out of starvation: the first done or worked row since it
  /// started starving, when undoing that work and everything after it would leave the project
  /// starving now. A recovery from a share change, deactivation or time passing has no cause.
  static func recoveryCause(_ db: Database, project: UUID, context: EngineContext) throws -> UUID? {
    guard
      let starvedAt = try Date.fetchOne(
        db,
        sql: "SELECT MAX(at) FROM history WHERE kind = 'projectStarving' AND projectId = ?",
        arguments: [project])
    else { return nil }
    let undone = try cancelled(db)
    let work = try Row.fetchAll(
      db,
      sql: """
        SELECT id, taskId, kind, at, minutes FROM history
        WHERE projectId = ? AND kind IN ('done', 'worked') ORDER BY at, rowid
        """, arguments: [project]
    ).filter { !undone.contains($0["id"]) }
    guard let cause = work.first(where: { ($0["at"] as Date) >= starvedAt }) else { return nil }
    let causeAt: Date = cause["at"]
    let undoneWork = work.filter { ($0["at"] as Date) >= causeAt }
    var before = context
    before.lastWorked[project] = work.map { $0["at"] as Date }.filter { $0 < causeAt }.max()
    // Every calendar the app uses has weeks.
    let weekStart = context.calendar.dateInterval(of: .weekOfYear, for: context.now)!.start
    let minutes = undoneWork.filter { ($0["at"] as Date) >= weekStart }
      .reduce(0) { $0 + ($1["minutes"] as Int) }
    before.minutesWorkedThisWeek[project] = max(
      0, (context.minutesWorkedThisWeek[project] ?? 0) - minutes)
    let finished = Set(
      undoneWork.filter { $0["kind"] as String == "done" }.compactMap { $0["taskId"] as UUID? })
    for index in before.tasks.indices
    where finished.contains(before.tasks[index].id) && before.tasks[index].status == .done {
      before.tasks[index].status = .next
    }
    return before.starvingProjects.contains { $0.id == project } ? cause["id"] : nil
  }

  /// A task closed after its deadline missed it, even when no sync ran in between.
  public func recordDeadlineMissed(task: UUID, project: UUID?, deadline: Date) throws {
    try writer.write {
      try Self.logMissed($0, .deadlineMissed, task: task, project: project, at: deadline)
    }
  }

  /// Logs a missed deadline or appointment once per task and time, stamped in `detail`.
  static func logMissed(
    _ db: Database, _ kind: HistoryRecord.Kind, task: UUID, project: UUID?, at time: Date
  ) throws {
    let detail = ISO8601DateFormatter().string(from: time)
    let logged =
      try Bool.fetchOne(
        db,
        sql: "SELECT EXISTS (SELECT 1 FROM history WHERE kind = ? AND taskId = ? AND detail = ?)",
        arguments: [kind.rawValue, task, detail]) ?? false
    if !logged {
      try HistoryRecord(taskId: task, projectId: project, kind: kind, at: time, detail: detail)
        .insertWithFacts(db)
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

  /// Resume at the first day without details, including on upgrade from totals only.
  public func calendarSampledThrough() throws -> LocalDay? {
    try writer.read { db in
      try String.fetchOne(
        db, sql: "SELECT MAX(day) FROM statSample WHERE metric = ?",
        arguments: [StatMetric.travelSample]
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
    // Preserve the first empty observation before replacing it with a later size.
    if metric == StatMetric.inboxSample && current == 0 {
      try db.execute(
        sql: """
          INSERT OR IGNORE INTO statSample (day, metric, value, takenAt)
          SELECT day, 'inbox.zero', value, takenAt FROM statSample WHERE day = ? AND metric = ?
          """, arguments: [day.iso, metric])
    }
    try db.execute(
      sql: """
        INSERT INTO statSample (day, metric, value, takenAt) VALUES (?, ?, ?, ?)
        ON CONFLICT (day, metric) DO UPDATE SET value = excluded.value, takenAt = excluded.takenAt
        """, arguments: [day.iso, metric, value, now])
  }
}
