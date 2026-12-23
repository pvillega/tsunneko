import Foundation

/// A day the owner is off (C28, R2-Q6). Full holidays exclude work; half holidays only halve capacity.
public struct Holiday: Hashable, Sendable {
  public var day: Date
  public var isHalf: Bool

  public init(day: Date, isHalf: Bool = false) {
    self.day = day
    self.isHalf = isHalf
  }
}

/// Tunable numbers for the selection engine. Defaults come from the requirements.
public struct EngineSettings: Hashable, Sendable {
  /// How long before a commitment's leave-by time the Now view's next-commitment row grows into a
  /// countdown card. The commitment itself takes over at leave-by (Q7).
  public var headsUpMinutes = 10
  /// Working days without work on a project before the starvation guard picks it (Q11).
  public var starvationWorkingDays = 3
  /// A project counts as below its share when it has worked less than this fraction of
  /// its pro-rated weekly share, once that share is at least `minimumShareMinutes`.
  public var belowShareFraction = 0.5
  public var minimumShareMinutes = 60
  /// How long a cue reminder ranks high after its time (R4-Q1).
  public var cueBoostMinutes = 60
  /// Length assumed for an appointment reminder without an estimate.
  public var defaultAppointmentMinutes = 30

  public init() {}
}

/// Everything the engine needs, as plain values. The Apple layer and the store build this.
public struct EngineContext: Sendable {
  public var now: Date
  public var calendar: Calendar
  /// Weekly windows of work hours (Q10). Interval windows are ignored here.
  public var workHours: [AvailabilityWindow]
  public var holidays: [Holiday]
  public var areas: [Area]
  public var projects: [Project]
  public var tasks: [TaskItem]
  public var events: [CalendarEvent]
  /// Calendars chosen for the exception (Q7); nil means every calendar.
  public var commitmentCalendarIDs: Set<String>?
  public var marks: [OccurrenceKey: OccurrenceMark]
  /// Keyed by `OccurrenceKey.seriesID`.
  public var classifications: [String: EventClassification]
  /// When each project was last worked on (a task done or worked from it).
  public var lastWorked: [UUID: Date]
  /// Minutes worked on each project since the start of the current week.
  public var minutesWorkedThisWeek: [UUID: Int]
  public var settings: EngineSettings

  public init(
    now: Date, calendar: Calendar, workHours: [AvailabilityWindow] = [],
    holidays: [Holiday] = [], areas: [Area] = [], projects: [Project] = [],
    tasks: [TaskItem] = [], events: [CalendarEvent] = [],
    commitmentCalendarIDs: Set<String>? = nil, marks: [OccurrenceKey: OccurrenceMark] = [:],
    classifications: [String: EventClassification] = [:], lastWorked: [UUID: Date] = [:],
    minutesWorkedThisWeek: [UUID: Int] = [:], settings: EngineSettings = EngineSettings()
  ) {
    self.now = now
    self.calendar = calendar
    self.workHours = workHours
    self.holidays = holidays
    self.areas = areas
    self.projects = projects
    self.tasks = tasks
    self.events = events
    self.commitmentCalendarIDs = commitmentCalendarIDs
    self.marks = marks
    self.classifications = classifications
    self.lastWorked = lastWorked
    self.minutesWorkedThisWeek = minutesWorkedThisWeek
    self.settings = settings
  }
}

/// Something fixed in time that takes over the Now view (C3, Q7, R4-Q1).
public enum Commitment: Hashable, Sendable {
  case event(CalendarEvent)
  case appointment(TaskItem)

  public var title: String {
    switch self {
    case .event(let event): event.title
    case .appointment(let task): task.title
    }
  }
}

/// Why the engine picked a task. The UI turns it into the "why" line.
public enum PickReason: Hashable, Sendable {
  /// A cue reminder whose time has just come.
  case cueDue
  /// The starvation guard chose this project (Q11): unseen for `unseenDays` working days,
  /// or, when nil, behind its share of the week.
  case starving(projectID: UUID, unseenDays: Int?)
  /// The first eligible task in plan order, in the tier the hour favours.
  case planOrder(duringWorkHours: Bool)
}

public struct Pick: Hashable, Sendable {
  public var task: TaskItem
  public var reason: PickReason
}

public enum NowDecision: Hashable, Sendable {
  case commitment(Commitment)
  case task(Pick)
  case nothing
}

/// The full Now view: one decision plus the context lines around it.
public struct NowView: Hashable, Sendable {
  public var decision: NowDecision
  /// All-day events for today, shown as a strip above the task (Q7).
  public var allDay: [CalendarEvent]
  /// Starving projects the pick did not serve, for the "Waiting: X" line and Swap (Q11).
  public var waiting: [Project]
  /// Appointment reminders from earlier days that were not done (R4-Q1).
  public var missed: [TaskItem]
}

extension EngineContext {
  // MARK: Days and hours

  /// A day off in Calendar wins over a half holiday marked in the app (OPEN-2).
  func holiday(on date: Date) -> Holiday? {
    let marked = holidays.first { calendar.isDate($0.day, inSameDayAs: date) }
    if let marked, !marked.isHalf { return marked }
    return events.first { event in
      isDayOff(event) && marks[event.key] != .skipped && event.start <= date && date < event.end
    }.map { Holiday(day: calendar.startOfDay(for: $0.start)) } ?? marked
  }

  /// An all-day event classified as time off, or an all-day event shown as busy in a commitment
  /// calendar unless classified as something else (7b: a busy all-day event is enough).
  public func isDayOff(_ event: CalendarEvent) -> Bool {
    guard event.isAllDay else { return false }
    switch classifications[event.key.seriesID] {
    case .timeOff: return true
    case .birthday, .anniversary, .info, .ignore: return false
    case .busy, nil:
      let busy = event.availability == .busy || event.availability == .unavailable
      let inCalendars = commitmentCalendarIDs?.contains(event.calendarID) ?? true
      return busy && inCalendars && !event.isCancelled && !event.isDeclined
    }
  }

  public func isFullHoliday(_ date: Date) -> Bool { holiday(on: date).map { !$0.isHalf } ?? false }

  func isWorkDay(_ date: Date) -> Bool {
    let weekday = calendar.component(.weekday, from: date)
    let scheduled = workHours.contains {
      if case .weekly(let days, _, _) = $0 { return days.contains(weekday) }
      return false
    }
    return scheduled && !isFullHoliday(date)
  }

  public var isWorkTime: Bool {
    !isFullHoliday(now) && workHours.contains { $0.contains(now, calendar: calendar) }
  }

  var startOfToday: Date { calendar.startOfDay(for: now) }
  var endOfToday: Date { calendar.date(byAdding: .day, value: 1, to: startOfToday)! }

  func area(_ id: UUID) -> Area? { areas.first { $0.id == id } }
  func project(_ id: UUID?) -> Project? { id.flatMap { id in projects.first { $0.id == id } } }

  // MARK: Calendar

  /// Whether an event is a commitment at all, ignoring time (Q7, C23, C27).
  func isCommitment(_ event: CalendarEvent) -> Bool {
    guard !event.isAllDay, !event.isCancelled, !event.isDeclined, event.availability != .free,
      marks[event.key] == nil
    else { return false }
    if let ids = commitmentCalendarIDs, !ids.contains(event.calendarID) { return false }
    switch classifications[event.key.seriesID] {
    case .ignore, .info, .timeOff: return false
    case .busy, .birthday, .anniversary, nil: return true
    }
  }

  /// When to leave, and when the event takes over the Now view: its start minus travel (Q7).
  func leaveBy(_ event: CalendarEvent) -> Date {
    event.start.addingTimeInterval(-Double(event.travelMinutes ?? 0) * 60)
  }

  func appointmentEnd(_ task: TaskItem) -> Date? {
    guard let time = task.time else { return nil }
    let minutes = task.estimate?.likely ?? settings.defaultAppointmentMinutes
    return time.addingTimeInterval(Double(minutes) * 60)
  }

  var allDayToday: [CalendarEvent] {
    events.filter { event in
      event.isAllDay && marks[event.key] == nil
        && classifications[event.key.seriesID] != .ignore
        && event.start < endOfToday && event.end > startOfToday
    }.sorted { $0.title < $1.title }
  }

  func currentCommitment() -> Commitment? {
    let events = events.filter {
      isCommitment($0) && leaveBy($0) <= now && now < $0.end
    }.map { (start: $0.start, commitment: Commitment.event($0)) }
    let appointments = tasks.compactMap { task -> (start: Date, commitment: Commitment)? in
      guard task.status == .next, task.isAppointment, let time = task.time,
        let end = appointmentEnd(task), time <= now, now < end
      else { return nil }
      return (time, .appointment(task))
    }
    return (events + appointments).min { $0.start < $1.start }?.commitment
  }

  var missedAppointments: [TaskItem] {
    tasks.filter { task in
      task.status == .next && task.isAppointment && task.time.map { $0 < startOfToday } ?? false
    }.sorted { $0.time! < $1.time! }
  }

  // MARK: Tasks

  /// Whether a task can be done at `date`, ignoring rank (filter step of the engine).
  func isEligible(_ task: TaskItem, at date: Date) -> Bool {
    guard task.status == .next, !task.isAppointment, let area = area(task.areaID) else {
      return false
    }
    if let deferUntil = task.deferUntil, deferUntil > date { return false }
    if let snoozed = task.snoozedUntil, snoozed > date { return false }
    if let time = task.time, time > date { return false }
    if area.kind == .work && isFullHoliday(date) { return false }
    if let projectID = task.projectID {
      guard let project = project(projectID), project.status == .active,
        project.isOpen(at: date, calendar: calendar)
      else { return false }
    }
    return true
  }

  public func isEligibleNow(_ task: TaskItem) -> Bool { isEligible(task, at: now) }

  func isCueDue(_ task: TaskItem) -> Bool {
    guard let time = task.time, task.timedKind == .cue else { return false }
    return time <= now && now < time.addingTimeInterval(Double(settings.cueBoostMinutes) * 60)
  }

  /// 0 for the tier the current hour favours (C4): work during work hours, the rest outside.
  func tier(of task: TaskItem) -> Int {
    let isWork = area(task.areaID)?.kind == .work
    return isWork == isWorkTime ? 0 : 1
  }

  /// Plan order (Q12, D6): FVP rank, then real deadline, then age.
  public static func planOrder(_ lhs: TaskItem, _ rhs: TaskItem) -> Bool {
    switch (lhs.planRank, rhs.planRank) {
    case (let l?, let r?) where l != r: return l < r
    case (.some, nil): return true
    case (nil, .some): return false
    default: break
    }
    switch (lhs.deadline, rhs.deadline) {
    case (let l?, let r?) where l != r: return l < r
    case (.some, nil): return true
    case (nil, .some): return false
    default: break
    }
    return lhs.createdAt < rhs.createdAt
  }

  // MARK: Starvation

  /// Working days after the day `since` up to and including today. For non-work areas every day counts.
  func daysSince(_ since: Date, workOnly: Bool) -> Int {
    var count = 0
    // Back to the start of each day, which is not midnight where daylight saving starts at midnight.
    func dayAfter(_ day: Date) -> Date {
      calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: day)!)
    }
    var day = dayAfter(calendar.startOfDay(for: since))
    while day <= startOfToday {
      if !workOnly || isWorkDay(day) { count += 1 }
      day = dayAfter(day)
    }
    return count
  }

  /// Fraction of the current week that has passed, by calendar days, 0...1.
  var weekFractionElapsed: Double {
    guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return 0 }
    return now.timeIntervalSince(week.start) / week.duration
  }

  /// How starving a project is, or nil when it is not. Higher is more starving.
  func starvation(of project: Project) -> Double? {
    guard project.status == .active, let area = area(project.areaID) else { return nil }
    var score = unseenDays(project).map(Double.init)
    let expected = project.share * area.weeklyHours * 60 * weekFractionElapsed
    let worked = Double(minutesWorkedThisWeek[project.id] ?? 0)
    if expected >= Double(settings.minimumShareMinutes),
      worked < expected * settings.belowShareFraction
    {
      score = max(score ?? 0, 1 - worked / expected)
    }
    return score
  }

  /// Working days since the project was last worked on, when that reaches the starvation threshold.
  public func unseenDays(_ project: Project) -> Int? {
    guard let last = lastWorked[project.id], let area = area(project.areaID) else { return nil }
    let days = daysSince(last, workOnly: area.kind == .work)
    return days >= settings.starvationWorkingDays ? days : nil
  }

  /// Starving projects, most starving first.
  /// Only projects with a next action count: one with nothing to do is not waiting for the owner.
  public var starvingProjects: [Project] {
    projects.filter { project in
      tasks.contains { $0.projectID == project.id && $0.status == .next }
    }
    .compactMap { project in starvation(of: project).map { (project, $0) } }
    .sorted { $0.1 > $1.1 }.map(\.0)
  }

  // MARK: Now

  /// The Now view (C2, C3): one commitment or one task, never more.
  public func nowView() -> NowView {
    let starving = starvingProjects
    let allDay = allDayToday
    let missed = missedAppointments
    if let commitment = currentCommitment() {
      return NowView(
        decision: .commitment(commitment), allDay: allDay, waiting: starving, missed: missed)
    }
    let eligible = tasks.filter { isEligible($0, at: now) }
    guard !eligible.isEmpty else {
      return NowView(decision: .nothing, allDay: allDay, waiting: starving, missed: missed)
    }
    let pick: Pick
    if let cue = eligible.filter(isCueDue).sorted(by: { $0.time! < $1.time! }).first {
      pick = Pick(task: cue, reason: .cueDue)
    } else {
      let bestTier = eligible.map(tier).min()!
      let candidates = eligible.filter { tier(of: $0) == bestTier }.sorted(by: Self.planOrder)
      if let project = starving.first(where: { project in
        candidates.contains { $0.projectID == project.id }
      }) {
        let task = candidates.first { $0.projectID == project.id }!
        pick = Pick(
          task: task, reason: .starving(projectID: project.id, unseenDays: unseenDays(project)))
      } else {
        pick = Pick(task: candidates[0], reason: .planOrder(duringWorkHours: isWorkTime))
      }
    }
    let waiting = starving.filter { $0.id != pick.task.projectID }
    return NowView(decision: .task(pick), allDay: allDay, waiting: waiting, missed: missed)
  }
}
