import Foundation

/// The Today view (C10, R2-Q4): today's calendar plus each project's next tasks, to spot parallel work.
public struct TodayView: Hashable, Sendable {
  public struct Group: Hashable, Sendable {
    /// nil for an area's single actions.
    public var project: Project?
    public var area: Area
    public var tasks: [TaskItem]
    public var isStarving: Bool
    /// Minutes behind the project's share of the week so far; nil for single actions.
    public var minutesBehindShare: Int? = nil
  }

  /// Timed commitments today, events and appointment reminders, in start order.
  public var commitments: [Commitment]
  public var allDay: [CalendarEvent]
  public var groups: [Group]
}

extension EngineContext {
  /// Whether a task can be done at some point between now and the end of today.
  func isEligibleToday(_ task: TaskItem) -> Bool {
    guard !task.isAppointment else { return false }
    let rest = DateInterval(start: now, end: endOfToday)
    var earliest = now
    for date in [task.deferUntil, task.snoozedUntil, task.time].compactMap({ $0 }) {
      earliest = max(earliest, date)
    }
    guard earliest < endOfToday else { return false }
    if let project = project(task.projectID), !project.windows.isEmpty {
      let window = DateInterval(start: earliest, end: rest.end)
      guard
        let opening = project.windows.compactMap({
          $0.firstOpening(in: window, calendar: calendar)
        }).min()
      else { return false }
      earliest = opening
    }
    var probe = task
    probe.deferUntil = nil
    probe.snoozedUntil = nil
    probe.time = nil
    return isEligible(probe, at: earliest)
  }

  public func todayView(tasksPerProject: Int = 3) -> TodayView {
    let eventItems = events.filter {
      isCommitment($0) && $0.start < endOfToday && $0.end > startOfToday
    }.map { (start: $0.start, item: Commitment.event($0)) }
    let appointmentItems = tasks.compactMap { task -> (start: Date, item: Commitment)? in
      guard task.status == .next, task.isAppointment, let time = task.time,
        calendar.isDate(time, inSameDayAs: now)
      else { return nil }
      return (time, .appointment(task))
    }
    let commitments = (eventItems + appointmentItems).sorted { $0.start < $1.start }.map(\.item)

    let starving = Set(starvingProjects.map(\.id))
    let eligible = tasks.filter(isEligibleToday).sorted(by: Self.planOrder)
    var groups: [TodayView.Group] = []
    for project in projects where project.status == .active {
      guard let area = area(project.areaID) else { continue }
      let next = eligible.filter { $0.projectID == project.id }.prefix(tasksPerProject)
      if next.isEmpty { continue }
      groups.append(
        .init(
          project: project, area: area, tasks: Array(next),
          isStarving: starving.contains(project.id),
          minutesBehindShare: minutesBehindShare(project)))
    }
    groups.sort { lhs, rhs in
      let l = lhs.project!.share * lhs.area.weeklyHours
      let r = rhs.project!.share * rhs.area.weeklyHours
      return l != r ? l > r : lhs.project!.name < rhs.project!.name
    }
    for area in areas {
      let single = eligible.filter { $0.areaID == area.id && $0.projectID == nil }
        .prefix(tasksPerProject)
      if !single.isEmpty {
        groups.append(.init(project: nil, area: area, tasks: Array(single), isStarving: false))
      }
    }
    return TodayView(commitments: commitments, allDay: allDayToday, groups: groups)
  }
}
