import Foundation

// Stats: day, week, month and Annual Review year totals computed from the event log (the
// "Stats storage and export" design). Everything here is pure, so any period can be recomputed
// exactly; the store keeps the results as a cache.

/// A calendar date where something happened, independent of time zones once it is made.
public struct LocalDay: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
  /// Days since 1 January 1970.
  public let ordinal: Int

  public init(ordinal: Int) { self.ordinal = ordinal }

  public init(year: Int, month: Int, day: Int) {
    let date = Self.utc.date(from: DateComponents(year: year, month: month, day: day))!
    ordinal = Int((date.timeIntervalSince1970 / 86400).rounded(.down))
  }

  /// The day `date` falls on at `utcOffset` seconds from UTC, or in `timeZone` when the offset
  /// was not recorded.
  public init(_ date: Date, utcOffset: Int?, timeZone: TimeZone) {
    let offset = utcOffset ?? timeZone.secondsFromGMT(for: date)
    ordinal = Int(((date.timeIntervalSince1970 + Double(offset)) / 86400).rounded(.down))
  }

  /// The day `date` falls on in `calendar`'s time zone.
  public init(_ date: Date, calendar: Calendar) {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    self.init(year: parts.year!, month: parts.month!, day: parts.day!)
  }

  /// Reads `2026-12-07`.
  public init?(iso: String) {
    let parts = iso.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    self.init(year: parts[0], month: parts[1], day: parts[2])
  }

  static let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }()

  var utcMidnight: Date { Date(timeIntervalSince1970: Double(ordinal) * 86400) }

  public var year: Int { Self.utc.component(.year, from: utcMidnight) }
  public var month: Int { Self.utc.component(.month, from: utcMidnight) }
  public var day: Int { Self.utc.component(.day, from: utcMidnight) }
  /// 1 is Sunday, as in `Calendar`.
  public var weekday: Int { (ordinal + 4) % 7 + 1 }

  /// `2026-12-07`, for storage and the CSV.
  public var iso: String {
    let parts = Self.utc.dateComponents([.year, .month, .day], from: utcMidnight)
    return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
  }

  public var description: String { iso }

  public func adding(days: Int) -> LocalDay { LocalDay(ordinal: ordinal + days) }

  /// The same date one `component` earlier or later; a day the month lacks becomes its last day.
  public func adding(_ component: Calendar.Component, _ value: Int) -> LocalDay {
    let date = Self.utc.date(byAdding: component, value: value, to: utcMidnight)!
    return LocalDay(ordinal: Int((date.timeIntervalSince1970 / 86400).rounded(.down)))
  }

  /// Midnight starting this day in `calendar`'s time zone.
  public func start(in calendar: Calendar) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day))!
  }

  public static func < (lhs: LocalDay, rhs: LocalDay) -> Bool { lhs.ordinal < rhs.ordinal }

  public init(from decoder: any Decoder) throws {
    let text = try decoder.singleValueContainer().decode(String.self)
    guard let day = LocalDay(iso: text) else {
      throw DecodingError.dataCorrupted(
        .init(codingPath: decoder.codingPath, debugDescription: text))
    }
    self = day
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(iso)
  }
}

public enum StatPeriodKind: String, CaseIterable, Codable, Sendable {
  case day, week, month, year

  var component: Calendar.Component {
    switch self {
    case .day: .day
    case .week: .weekOfYear
    case .month: .month
    case .year: .year
    }
  }
}

/// A day, a week, a calendar month or an Annual Review year. `end` is the last day, inclusive.
public struct StatPeriod: Hashable, Codable, Sendable {
  public var kind: StatPeriodKind
  public var start: LocalDay
  public var end: LocalDay

  public init(kind: StatPeriodKind, start: LocalDay, end: LocalDay) {
    self.kind = kind
    self.start = start
    self.end = end
  }

  public var range: ClosedRange<LocalDay> { start...end }
}

/// Where periods start: weeks on the Mac's first weekday, years on the Annual Review date.
/// Months are calendar months.
public struct StatsCalendar: Hashable, Sendable {
  /// 1 is Sunday, as in `Calendar.firstWeekday`.
  public var firstWeekday: Int
  public var yearStart: MonthDay

  public init(firstWeekday: Int, yearStart: MonthDay) {
    self.firstWeekday = firstWeekday
    self.yearStart = yearStart
  }

  /// Changes when a period boundary changes, so the store knows to rebuild.
  public var fingerprint: String {
    "week:\(firstWeekday) year:\(yearStart.month)-\(yearStart.day)"
  }

  public func period(_ kind: StatPeriodKind, containing day: LocalDay) -> StatPeriod {
    switch kind {
    case .day:
      return StatPeriod(kind: .day, start: day, end: day)
    case .week:
      let start = day.adding(days: -((day.weekday - firstWeekday + 7) % 7))
      return StatPeriod(kind: .week, start: start, end: start.adding(days: 6))
    case .month:
      let start = LocalDay(year: day.year, month: day.month, day: 1)
      return StatPeriod(kind: .month, start: start, end: start.adding(.month, 1).adding(days: -1))
    case .year:
      var start = yearStart(in: day.year)
      if start > day { start = yearStart(in: day.year - 1) }
      return StatPeriod(
        kind: .year, start: start, end: yearStart(in: start.year + 1).adding(days: -1))
    }
  }

  /// The Annual Review date in `year`; 29 February becomes 28 February in a common year.
  func yearStart(in year: Int) -> LocalDay {
    let first = LocalDay(year: year, month: yearStart.month, day: 1)
    let last = first.adding(.month, 1).adding(days: -1).day
    return first.adding(days: min(max(yearStart.day, 1), last) - 1)
  }

  public func previous(_ period: StatPeriod) -> StatPeriod {
    self.period(period.kind, containing: period.start.adding(days: -1))
  }

  public func next(_ period: StatPeriod) -> StatPeriod {
    self.period(period.kind, containing: period.end.adding(days: 1))
  }

  /// Every period of `kind` that overlaps `range`, oldest first.
  public func periods(_ kind: StatPeriodKind, overlapping range: ClosedRange<LocalDay>)
    -> [StatPeriod]
  {
    var result: [StatPeriod] = []
    var period = self.period(kind, containing: range.lowerBound)
    while period.start <= range.upperBound {
      result.append(period)
      period = next(period)
    }
    return result
  }

  /// What a period is compared with: so far this period against the same point in the previous
  /// one, or a finished period against the whole previous one. A date the shorter period lacks,
  /// such as 31 March against February, becomes its last day.
  public func comparison(for period: StatPeriod, today: LocalDay)
    -> (current: ClosedRange<LocalDay>, previous: ClosedRange<LocalDay>)
  {
    let previous = self.previous(period)
    // The last day is still under way, so it is compared up to the same point too.
    guard today <= period.end else { return (period.range, previous.range) }
    let current = period.start...max(period.start, today)
    let sameDay = current.upperBound.adding(period.kind.component, -1)
    return (current, previous.start...min(max(sameDay, previous.start), previous.end))
  }
}

public enum EstimateFeedback: String, Codable, CaseIterable, Sendable {
  case shorter, aboutRight, longer
}

public enum EstimateBand: String, CaseIterable, Sendable {
  case upTo15, from16To60, over60

  public init(likely: Int) {
    switch likely {
    case ...15: self = .upTo15
    case ...60: self = .from16To60
    default: self = .over60
    }
  }
}

/// Seconds spent in each status, known together or not at all.
public struct TaskTiming: Hashable, Sendable {
  public var inbox: TimeInterval = 0
  public var next: TimeInterval = 0

  public init() {}
}

/// One event from the log, normalised for stats.
public struct StatEvent: Hashable, Sendable {
  public enum Kind: String, Sendable, CaseIterable {
    case done, dropped, merged, snoozed, captured, clarified, swapped, sentBack
    case pickShown, planned, deadlineMissed, appointmentMissed, projectStarving, projectRecovered
    case ritualDone, ritualSkipped, ritualExpired
    case checkIn, goalAchieved, goalDropped
    case occurrenceDone, occurrenceSkipped
  }

  public var kind: Kind
  public var day: LocalDay
  public var at: Date
  public var taskID: UUID?
  public var projectID: UUID?
  public var areaID: UUID?
  public var goalID: UUID?
  /// The ritual kind, check-in rating or pick reason.
  public var tag: String?
  public var actionSource: ActionSource?
  public var displacedTaskID: UUID?
  /// For done and clarified: when the task was captured.
  public var taskCreatedAt: Date?
  public var timing: TaskTiming?
  public var estimateLikely: Int?
  public var estimateWidth: Int?
  /// Reminders can report zero minutes even when the task had an estimate.
  public var estimateUnknown: Bool
  public var feedback: EstimateFeedback?
  /// Nil for completions recorded before appointment outcomes were saved.
  public var appointmentOnDay: Bool?

  public init(
    _ kind: Kind, day: LocalDay, at: Date, taskID: UUID? = nil, projectID: UUID? = nil,
    areaID: UUID? = nil, goalID: UUID? = nil, tag: String? = nil, taskCreatedAt: Date? = nil,
    timing: TaskTiming? = nil,
    estimateLikely: Int? = nil, estimateWidth: Int? = nil, estimateUnknown: Bool = false,
    feedback: EstimateFeedback? = nil, appointmentOnDay: Bool? = nil,
    actionSource: ActionSource? = nil, displacedTaskID: UUID? = nil
  ) {
    self.actionSource = actionSource
    self.displacedTaskID = displacedTaskID
    self.kind = kind
    self.day = day
    self.at = at
    self.taskID = taskID
    self.projectID = projectID
    self.areaID = areaID
    self.goalID = goalID
    self.tag = tag
    self.taskCreatedAt = taskCreatedAt
    self.timing = timing
    self.estimateLikely = estimateLikely
    self.estimateWidth = estimateWidth
    self.estimateUnknown = estimateUnknown
    self.feedback = feedback
    self.appointmentOnDay = appointmentOnDay
  }
}

/// A value read at a point in time, such as the inbox size, kept per local day.
public struct StatSample: Hashable, Sendable {
  public var day: LocalDay
  public var metric: String
  public var value: Double

  public init(day: LocalDay, metric: String, value: Double) {
    self.day = day
    self.metric = metric
    self.value = value
  }
}

public enum StatGroupKind: String, Codable, Sendable, CaseIterable { case all, area, project, goal }

/// One number for one period.
public struct StatValue: Hashable, Sendable {
  public var metric: String
  public var group: StatGroupKind
  public var groupID: UUID?
  /// nil when there is no data for the period, which is not the same as 0.
  public var value: Double?
  /// The period starts before this metric's data does.
  public var partial: Bool

  public init(
    metric: String, group: StatGroupKind = .all, groupID: UUID? = nil, value: Double?,
    partial: Bool = false
  ) {
    self.metric = metric
    self.group = group
    self.groupID = groupID
    self.value = value
    self.partial = partial
  }
}

/// A metric's stable id, unit and source. Ids are never renamed or reused: the CSV export and
/// the MCP tool promise that (rules in the design document).
public struct StatMetric: Hashable, Sendable {
  public enum Unit: String, Sendable { case count, days, minutes, percent }
  /// Where its data comes from, which decides where its data starts.
  public enum Source: String, Sendable, CaseIterable {
    /// History, rituals, check-ins and goals since the first history row.
    case log
    /// Events recorded only since stats shipped.
    case newEvents
    /// Daily samples taken by the app.
    case samples
    /// Calendar days sampled once they ended.
    case calendar
    case calendarDetails
    case appointmentOutcomes
    /// Estimate answers, recorded only since the estimate question shipped.
    case feedback
    case taskStages
    case pickActions
  }

  public var id: String
  public var unit: Unit
  public var source: Source

  init(_ id: String, _ unit: Unit = .count, _ source: Source = .log) {
    self.id = id
    self.unit = unit
    self.source = source
  }

  public static let all: [StatMetric] = {
    var metrics = [
      StatMetric("tasks.done"), StatMetric("tasks.dropped"), StatMetric("tasks.merged"),
      StatMetric("tasks.snoozed"), StatMetric("tasks.captured"),
      StatMetric("tasks.clarified", .count, .newEvents),
      StatMetric("deadlines.missed", .count, .newEvents),
      StatMetric("appointments.missed", .count, .newEvents),
      StatMetric("appointments.doneOnDay", .count, .appointmentOutcomes),
      StatMetric("time.toDone.median", .days),
      StatMetric("time.doneInInbox.median", .days, .taskStages),
      StatMetric("time.asNext.median", .days, .taskStages),
      StatMetric("time.inInbox.median", .days, .newEvents),
      StatMetric("inbox.size.end", .count, .samples),
      StatMetric("inbox.zeroDays", .count, .samples),
      StatMetric("plan.planned", .count, .newEvents),
      StatMetric("plan.kept", .count, .newEvents),
      StatMetric("plan.unplanned", .count, .newEvents),
      StatMetric("weeklyPlan.planned", .count, .log),
      StatMetric("weeklyPlan.kept", .count, .log),
      StatMetric("weeklyPlan.unplanned", .count, .log),
      StatMetric("projects.starved", .count, .newEvents),
      StatMetric("projects.recovered", .count, .newEvents),
      StatMetric("projects.swapped"),
      StatMetric("projects.neglectedMinutes", .minutes, .newEvents),
      StatMetric("projects.recoveryMinutes.mean", .minutes, .newEvents),
    ]
    metrics += pickMetrics
    for kind in Ritual.Kind.allCases {
      metrics += [
        StatMetric("rituals.\(kind.rawValue).done"), StatMetric("rituals.\(kind.rawValue).skipped"),
        StatMetric("rituals.\(kind.rawValue).expired", .count, .newEvents),
      ]
    }
    metrics += [
      StatMetric("goals.achieved"), StatMetric("goals.dropped"),
    ]
    metrics += GoalCheckIn.Rating.allCases.map { StatMetric("goals.checkIns.\($0.rawValue)") }
    metrics += [
      StatMetric("calendar.commitments", .count, .calendar),
      StatMetric("calendar.commitmentMinutes", .minutes, .calendar),
      StatMetric(travelSample, .minutes, .calendarDetails),
      StatMetric("calendar.unmarked", .count, .calendarDetails),
      StatMetric("calendar.daysOff", .days),
      StatMetric("calendar.marked.done"), StatMetric("calendar.marked.skipped"),
      StatMetric("estimates.missing"), StatMetric("estimates.coverage", .percent),
      StatMetric("estimates.width.mean", .minutes),
    ]
    for band in EstimateBand.allCases {
      let prefix = "estimates.\(band.rawValue)"
      metrics.append(StatMetric("\(prefix).answered", .count, .feedback))
      metrics += EstimateFeedback.allCases.map {
        StatMetric("\(prefix).\($0.rawValue)", .percent, .feedback)
      }
    }
    metrics.append(StatMetric("estimates.unknown"))
    return metrics
  }()

  private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
  public static func named(_ id: String) -> StatMetric? { byID[id] }

  /// The calendar sample metrics, kept per day by the app.
  public static let commitmentsSample = "calendar.commitments"
  public static let commitmentMinutesSample = "calendar.commitmentMinutes"
  public static let travelSample = "calendar.travelMinutes"
  public static let inboxSample = "inbox.size"
}

/// Everything stats are computed from, for a range of days.
public struct StatsInput: Sendable {
  /// Sorted by day.
  public private(set) var events: [StatEvent]
  /// Sorted by day.
  public private(set) var samples: [StatSample]
  /// Holidays by day: 1 for a full day, 0.5 for a half day.
  public var daysOff: [LocalDay: Double]
  /// The first day of each source's data; a source missing here has no data yet.
  public var dataStart: [StatMetric.Source: LocalDay]
  /// (task, day) pairs with a done event, across the whole input.
  let doneOnDay: Set<TaskDay>
  let weeklyPlans: [LocalDay: Set<UUID>]
  let neglectEvents: [StatEvent]
  public var timeZone: TimeZone = .current
  public var through: Date = .distantFuture

  struct TaskDay: Hashable {
    var task: UUID
    var day: LocalDay
  }

  public init(
    events: [StatEvent], samples: [StatSample] = [], daysOff: [LocalDay: Double] = [:],
    weeklyPlans: [LocalDay: Set<UUID>] = [:], dataStart: [StatMetric.Source: LocalDay]
  ) {
    self.weeklyPlans = weeklyPlans
    self.events = events.sorted { ($0.day, $0.at) < ($1.day, $1.at) }
    neglectEvents = self.events.filter {
      $0.kind == .projectStarving || $0.kind == .projectRecovered || $0.kind == .swapped
    }
    self.samples = samples.sorted { $0.day < $1.day }
    self.daysOff = daysOff
    self.dataStart = dataStart
    doneOnDay = Set(
      events.filter { $0.kind == .done }.compactMap { event in
        event.taskID.map { TaskDay(task: $0, day: event.day) }
      })
  }

  func events(in range: ClosedRange<LocalDay>) -> ArraySlice<StatEvent> {
    let lower = events.partitioningIndex { $0.day >= range.lowerBound }
    let upper = events.partitioningIndex { $0.day > range.upperBound }
    return events[lower..<max(lower, upper)]
  }

  func samples(in range: ClosedRange<LocalDay>) -> ArraySlice<StatSample> {
    let lower = samples.partitioningIndex { $0.day >= range.lowerBound }
    let upper = samples.partitioningIndex { $0.day > range.upperBound }
    return samples[lower..<max(lower, upper)]
  }
}

extension Array {
  /// The first index whose element satisfies `belongs`, for an array partitioned by it.
  fileprivate func partitioningIndex(where belongs: (Element) -> Bool) -> Int {
    var low = 0
    var high = count
    while low < high {
      let mid = (low + high) / 2
      if belongs(self[mid]) { high = mid } else { low = mid + 1 }
    }
    return low
  }
}

public enum StatsEngine {
  /// Every metric for the days in `range`. Counts are computed from the events in the range,
  /// never summed from smaller periods, so medians and distinct counts stay right.
  public static func compute(_ input: StatsInput, range: ClosedRange<LocalDay>) -> [StatValue] {
    let events = input.events(in: range)
    var values: [StatValue] = []

    func add(_ id: String, _ value: Double?, group: StatGroupKind = .all, groupID: UUID? = nil) {
      let source = StatMetric.named(id)!.source
      guard let start = input.dataStart[source], start <= range.upperBound else {
        values.append(StatValue(metric: id, group: group, groupID: groupID, value: nil))
        return
      }
      values.append(
        StatValue(
          metric: id, group: group, groupID: groupID, value: value,
          partial: range.lowerBound < start))
    }
    func count(_ kind: StatEvent.Kind, tag: String? = nil) -> Double {
      Double(events.filter { $0.kind == kind && (tag == nil || $0.tag == tag) }.count)
    }

    let done = events.filter { $0.kind == .done }
    for (metric, tasks) in [
      ("tasks.done", done), ("tasks.dropped", events.filter { $0.kind == .dropped }),
    ] {
      add(metric, Double(tasks.count))
      for (group, key) in [
        (StatGroupKind.area, \StatEvent.areaID), (.project, \StatEvent.projectID),
        (.goal, \StatEvent.goalID),
      ] {
        let counts = Dictionary(grouping: tasks.compactMap { $0[keyPath: key] }) { $0 }
        for (id, items) in counts.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
          add(metric, Double(items.count), group: group, groupID: id)
        }
      }
    }
    add("tasks.merged", count(.merged))
    add("tasks.snoozed", count(.snoozed))
    add("tasks.captured", count(.captured))
    add("tasks.clarified", count(.clarified))
    add("deadlines.missed", count(.deadlineMissed))
    add("appointments.missed", count(.appointmentMissed))
    add("appointments.doneOnDay", Double(done.filter { $0.appointmentOnDay == true }.count))
    add("time.toDone.median", median(days: done))
    let tracked = done.compactMap(\.timing)
    add("time.doneInInbox.median", medianDays(tracked.map(\.inbox)))
    add("time.asNext.median", medianDays(tracked.map(\.next)))
    add("time.inInbox.median", median(days: events.filter { $0.kind == .clarified }))

    let samples = input.samples(in: range)
    let inbox = samples.filter { $0.metric == StatMetric.inboxSample }
    add("inbox.size.end", inbox.last?.value)
    let zeroDays = Set(
      samples.filter {
        $0.metric == "inbox.zero" || ($0.metric == StatMetric.inboxSample && $0.value == 0)
      }.map(\.day))
    add("inbox.zeroDays", inbox.isEmpty ? nil : Double(zeroDays.count))

    pickStats(events, add: add)
    let planned = Set(
      events.filter { $0.kind == .planned }.compactMap { event in
        event.taskID.map { StatsInput.TaskDay(task: $0, day: event.day) }
      })
    add("plan.planned", Double(planned.count))
    add("plan.kept", Double(planned.filter(input.doneOnDay.contains).count))
    let daysPlanned = Set(planned.map(\.day))
    let outside = done.filter { event in
      guard let task = event.taskID, daysPlanned.contains(event.day) else { return false }
      return !planned.contains(.init(task: task, day: event.day))
    }
    add("plan.unplanned", daysPlanned.isEmpty ? nil : Double(outside.count))
    let weekly = input.weeklyAdherence(in: range)
    add("weeklyPlan.planned", weekly?.planned)
    add("weeklyPlan.kept", weekly?.kept)
    add("weeklyPlan.unplanned", weekly?.unplanned)
    add("projects.starved", count(.projectStarving))
    add("projects.recovered", count(.projectRecovered))
    add("projects.swapped", count(.swapped))
    neglectStats(input, range: range, add: add)

    for kind in Ritual.Kind.allCases {
      add("rituals.\(kind.rawValue).done", count(.ritualDone, tag: kind.rawValue))
      add("rituals.\(kind.rawValue).skipped", count(.ritualSkipped, tag: kind.rawValue))
      add("rituals.\(kind.rawValue).expired", count(.ritualExpired, tag: kind.rawValue))
    }

    add("goals.achieved", count(.goalAchieved))
    add("goals.dropped", count(.goalDropped))
    for rating in GoalCheckIn.Rating.allCases {
      let id = "goals.checkIns.\(rating.rawValue)"
      let checkIns = events.filter { $0.kind == .checkIn && $0.tag == rating.rawValue }
      add(id, Double(checkIns.count))
      let byGoal = Dictionary(grouping: checkIns.compactMap(\.goalID)) { $0 }
      for (goal, items) in byGoal.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
        add(id, Double(items.count), group: .goal, groupID: goal)
      }
    }

    for id in [
      StatMetric.commitmentsSample, StatMetric.commitmentMinutesSample,
      StatMetric.travelSample, "calendar.unmarked",
    ] {
      let days = samples.filter { $0.metric == id }
      add(id, days.isEmpty ? nil : days.map(\.value).reduce(0, +))
    }
    add(
      "calendar.daysOff",
      input.daysOff.filter { range.contains($0.key) }.values.reduce(0, +))
    add("calendar.marked.done", count(.occurrenceDone))
    add("calendar.marked.skipped", count(.occurrenceSkipped))

    func percent(_ part: Int, of total: Int) -> Double? {
      total == 0 ? nil : 100 * Double(part) / Double(total)
    }
    let known = done.filter { !$0.estimateUnknown }
    let estimated = known.filter { $0.estimateLikely != nil }
    add("estimates.unknown", Double(done.count - known.count))
    add("estimates.missing", Double(known.count - estimated.count))
    add("estimates.coverage", percent(estimated.count, of: known.count))
    let widths = estimated.compactMap(\.estimateWidth)
    add(
      "estimates.width.mean",
      widths.isEmpty ? nil : widths.map(Double.init).reduce(0, +) / Double(widths.count))
    for band in EstimateBand.allCases {
      let prefix = "estimates.\(band.rawValue)"
      let answers = estimated.compactMap { event in
        event.estimateLikely.map(EstimateBand.init) == band ? event.feedback : nil
      }
      add("\(prefix).answered", Double(answers.count))
      for answer in EstimateFeedback.allCases {
        add(
          "\(prefix).\(answer.rawValue)",
          percent(answers.filter { $0 == answer }.count, of: answers.count))
      }
    }
    return values
  }

  /// The median of the days from capture to each event, or nil when no event has a capture time.
  static func median(days events: [StatEvent]) -> Double? {
    medianDays(
      events.compactMap { event in
        event.taskCreatedAt.map { max(0, event.at.timeIntervalSince($0)) }
      })
  }

  static func medianDays(_ seconds: [TimeInterval]) -> Double? {
    let days = seconds.map { $0 / 86400 }.sorted()
    guard !days.isEmpty else { return nil }
    let mid = days.count / 2
    let value = days.count % 2 == 1 ? days[mid] : (days[mid - 1] + days[mid]) / 2
    return (value * 10).rounded() / 10
  }
}
