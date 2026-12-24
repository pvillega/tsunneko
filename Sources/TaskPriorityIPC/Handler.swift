import Foundation
import TaskPriorityCore
import TaskPriorityStore

/// Answers IPC requests with the same `TaskService` the UI uses, so MCP calls follow the same
/// rules (R2-Q10). The app passes its engine context and a closure to run after every change.
public struct IPCHandler: Sendable {
  public var service: TaskService
  public var engineContext: @Sendable (Date) throws -> EngineContext
  /// Runs after a change, so the app syncs and its views recompute.
  public var changed: @Sendable () -> Void
  public var calendar: Calendar
  public var clock: @Sendable () -> Date
  /// Where stats periods start, from the owner's settings.
  public var statsConfig: @Sendable () -> StatsConfig
  /// Every habit streak as of a time, paused on the owner's days off. Without one, streaks
  /// count Monday to Friday as work days and know no holidays.
  public var streaks: (@Sendable (Date) throws -> [Streak])?

  public init(
    service: TaskService, engineContext: @escaping @Sendable (Date) throws -> EngineContext,
    changed: @escaping @Sendable () -> Void = {}, calendar: Calendar = .autoupdatingCurrent,
    clock: @escaping @Sendable () -> Date = { Date() },
    statsConfig: (@Sendable () -> StatsConfig)? = nil,
    streaks: (@Sendable (Date) throws -> [Streak])? = nil
  ) {
    self.streaks = streaks
    self.service = service.from(.mcp)
    self.engineContext = engineContext
    self.changed = changed
    self.calendar = calendar
    self.clock = clock
    self.statsConfig =
      statsConfig ?? {
        StatsConfig(
          calendar: StatsCalendar(firstWeekday: calendar.firstWeekday, yearStart: .newYear),
          timeZone: calendar.timeZone)
      }
  }

  public func handle(_ request: IPCRequest) -> IPCResponse {
    let now = clock()
    do {
      switch request {
      case .capture(let text):
        // One call is one capture, not a bulk import that could flood the inbox.
        guard text.utf8.count <= Self.maxCaptureBytes,
          text.split(whereSeparator: \.isNewline).count <= Self.maxCaptureLines
        else {
          throw IPCError.badMessage(
            "Capture at most \(Self.maxCaptureLines) lines and \(Self.maxCaptureBytes) bytes at once."
          )
        }
        let created = try service.capture(text, calendar: calendar, now: now)
        guard !created.isEmpty else { return .failure("Nothing to capture.") }
        changed()
        return .tasks(try created.map(summary))
      case .now:
        return .now(try nowResult(try engineContext(now).nowView()))
      case .today:
        return .today(try todayResult(try engineContext(now).todayView()))
      case .complete(let id, let feedback):
        let record = try service.complete(id, now: now, feedback: feedback)
        changed()
        return .task(try summary(record))
      case .snooze(let request):
        let until: Date
        if let date = request.until {
          try checkDate(date, "until", now: now)
          until = date
        } else if let name = request.preset, let preset = SnoozePreset(rawValue: name) {
          until = preset.until(from: now, calendar: calendar)
        } else {
          let presets = SnoozePreset.allCases.map(\.rawValue).joined(separator: ", ")
          return .failure("Give `until` or a preset: \(presets).")
        }
        guard until > now else { return .failure("The snooze must end in the future.") }
        let record = try service.snooze(
          request.id, until: until, resumeNote: request.resumeNote, now: now)
        changed()
        return .task(try summary(record))
      case .status(let id, let status):
        // Done goes through `complete`, which logs the work; back to the inbox is not an action.
        guard status != .inbox, status != .done else {
          throw IPCError.badMessage("status must be next, waiting, someday or dropped.")
        }
        let record = try service.setStatus(id, status, now: now)
        changed()
        return .task(try summary(record))
      case .list(let request):
        return .list(try list(request))
      case .clarify(let request):
        let record = try clarify(request, now: now)
        changed()
        return .task(try summary(record))
      case .goals:
        return .goals(try goals(now: now))
      case .stats(let request):
        return .stats(try stats(request, now: now))
      }
    } catch {
      return .failure("\(error)")
    }
  }

  // MARK: Requests

  private func list(_ request: ListRequest) throws -> ListResult {
    let statuses = Set(request.statuses ?? [.inbox, .next])
    var records = try service.store.tasks(statuses: statuses)
    if let name = request.project {
      let project = try resolveProject(name)
      records = records.filter { $0.projectId == project.id }
    }
    let areas = try service.store.areas()
    return ListResult(
      tasks: try records.map(summary),
      projects: try service.store.projects().map { project in
        ProjectSummary(
          name: project.name, area: areas.first { $0.id == project.areaId }?.name,
          status: project.status)
      },
      areas: areas.map(\.name))
  }

  /// The same numbers and comparison as the Stats page, then each streak's run and best run
  /// at the end of the period and at the same point of the one before.
  private func stats(_ request: StatsRequest, now: Date) throws -> StatsSummary {
    guard request.period != .day else { throw StatsRequestError.period }
    let config = statsConfig()
    let report = try service.store.statsReport(
      request.period, offset: request.offset ?? 0, config: config, now: now)
    // Like the Stats page, a failure leaves streaks out rather than failing the call.
    let streaks =
      (try? streaks?(now)
        ?? service.store.streaks(
          config: config, now: now, workDays: [2, 3, 4, 5, 6], holidays: [])) ?? []
    return StatsSummary(
      period: report.period.kind, start: report.period.start.iso, end: report.period.end.iso,
      countedThrough: report.current.upperBound.iso,
      comparedWith: "\(report.previous.lowerBound.iso)/\(report.previous.upperBound.iso)",
      finished: report.finished, dataStart: report.dataStart?.iso,
      metrics: StatMetric.all.map { metric in
        StatsSummary.Metric(
          id: metric.id, unit: metric.unit.rawValue, value: report.value(metric.id),
          previous: report.previousValue(metric.id))
      }
        + streaks.flatMap { streak in
          let now = streak.standing(through: report.current.upperBound)
          let before = streak.standing(through: report.previous.upperBound)
          return [
            StatsSummary.Metric(
              id: streak.ids.current, unit: streak.unit, value: now.map { Double($0.current) },
              previous: before.map { Double($0.current) }),
            StatsSummary.Metric(
              id: streak.ids.best, unit: streak.unit, value: now.map { Double($0.best) },
              previous: before.map { Double($0.best) }),
          ]
        },
      groups: report.groups.map { group in
        StatsSummary.Group(
          kind: group.kind, id: group.id, name: group.kind == .goal ? nil : group.name,
          metrics: group.metrics.map { id in
            StatsSummary.Metric(
              id: id, unit: StatMetric.named(id)!.unit.rawValue, value: group.values[id],
              previous: group.previousValues[id])
          })
      },
      goalCheckIns: report.goalCheckIns.flatMap(GoalCheckInDay.totals))
  }

  /// Active goals first, by horizon, then achieved and dropped ones.
  private func goals(now: Date) throws -> [GoalSummary] {
    let store = service.store
    let areas = try store.areas()
    let projects = try store.projects()
    let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
    let minutes = try store.minutesWorked(since: weekStart)
    let checkIns = try store.checkIns()
    let order = Goal.Horizon.allCases
    return try store.goals().map(\.goal)
      .sorted {
        ($0.status == .active ? 0 : 1, order.firstIndex(of: $0.horizon)!)
          < ($1.status == .active ? 0 : 1, order.firstIndex(of: $1.horizon)!)
      }
      .map { goal in
        let serving = projects.filter { $0.goalId == goal.id }
        let latest = checkIns.first { $0.goalID == goal.id }
        return GoalSummary(
          id: goal.id, name: goal.name, doneWhen: goal.doneWhen, why: goal.why,
          obstacle: goal.obstacle, area: areas.first { $0.id == goal.areaID }?.name,
          horizon: goal.horizon, targetYear: goal.targetYear, status: goal.status,
          projects: serving.map { project in
            ProjectSummary(
              name: project.name, area: areas.first { $0.id == project.areaId }?.name,
              status: project.status)
          },
          minutesThisWeek: serving.reduce(0) { $0 + (minutes[$1.id] ?? 0) },
          latestCheckIn: latest.map { .init(rating: $0.rating, note: $0.note, at: $0.at) })
      }
  }

  private func clarify(_ request: ClarifyRequest, now: Date) throws -> TaskRecord {
    guard let record = try service.store.task(id: request.id), record.deletedAt == nil else {
      throw TaskServiceError.notFound(request.id)
    }
    let outcome: Clarification.Outcome
    switch request.outcome {
    case .next: outcome = .next
    case .someday: outcome = .someday
    case .done: outcome = .done
    case .drop: outcome = .drop
    case .waiting:
      guard let who = request.waitingFor, !who.isEmpty else {
        throw IPCError.badMessage("The waiting outcome needs `waitingFor`.")
      }
      outcome = .waiting(who: who, followUp: request.followUp)
    }
    for (name, date) in [
      ("deadline", request.deadline), ("time", request.time), ("deferUntil", request.deferUntil),
      ("followUp", request.followUp),
    ] {
      if let date { try checkDate(date, name, now: now) }
    }
    if let title = request.title, title.count > Self.maxTitleLength {
      throw IPCError.badMessage("A title can be at most \(Self.maxTitleLength) characters.")
    }
    var estimate: EstimateRange?
    if let value = request.estimate {
      guard value.min >= 0, value.min <= value.likely, value.likely <= value.max else {
        throw IPCError.badMessage("The estimate needs 0 ≤ min ≤ likely ≤ max minutes.")
      }
      // Minutes worked are summed, so an unbounded estimate could overflow every refresh.
      guard value.max <= Self.maxEstimate else {
        throw IPCError.badMessage(
          "The estimate's max can be at most \(Self.maxEstimate) minutes (a week).")
      }
      estimate = EstimateRange(min: value.min, likely: value.likely, max: value.max)
    }
    let answer = Clarification(
      title: request.title ?? record.title, outcome: outcome,
      areaID: try request.area.map { try resolveArea($0).id } ?? record.areaId,
      // An area without a project means the area's single actions, not the old project.
      projectID: try request.project.map { try resolveProject($0).id }
        ?? (request.area == nil ? record.projectId : nil),
      deferUntil: request.deferUntil ?? record.deferUntil,
      deadline: request.deadline ?? record.deadline, time: request.time ?? record.time,
      timedKind: request.timedKind ?? record.timedKind,
      estimate: estimate ?? record.item?.estimate)
    return try service.clarify(request.id, answer, now: now)
  }

  /// A date from a request must fall within this many years of now: stats rebuild every day from
  /// the oldest to the newest row, so a date centuries away would freeze them.
  static let maxYearsAway = 10

  private func checkDate(_ date: Date, _ name: String, now: Date) throws {
    guard let earliest = calendar.date(byAdding: .year, value: -Self.maxYearsAway, to: now),
      let latest = calendar.date(byAdding: .year, value: Self.maxYearsAway, to: now),
      date >= earliest, date <= latest
    else {
      throw IPCError.badMessage(
        "`\(name)` must be within \(Self.maxYearsAway) years of now.")
    }
  }

  static let maxEstimate = 7 * 24 * 60
  static let maxCaptureLines = 50
  static let maxCaptureBytes = 16 * 1024
  static let maxTitleLength = 500

  private func resolveProject(_ name: String) throws -> ProjectRecord {
    let projects = try service.store.projects()
    if let found = projects.first(where: { matches($0.id, $0.name, name) }) { return found }
    throw IPCError.badMessage(
      "No project named \(name). Projects: \(projects.map(\.name).joined(separator: ", ")).")
  }

  private func resolveArea(_ name: String) throws -> AreaRecord {
    let areas = try service.store.areas()
    if let found = areas.first(where: { matches($0.id, $0.name, name) }) { return found }
    throw IPCError.badMessage(
      "No area named \(name). Areas: \(areas.map(\.name).joined(separator: ", ")).")
  }

  private func matches(_ id: UUID, _ name: String, _ query: String) -> Bool {
    let query = query.trimmingCharacters(in: .whitespaces).trimmingCharacters(
      in: CharacterSet(charactersIn: "#@"))
    return UUID(uuidString: query) == id
      || name.compare(query, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
  }

  // MARK: Results

  private func summary(_ record: TaskRecord) throws -> TaskSummary {
    let project = try record.projectId.flatMap { id in
      try service.store.projects().first { $0.id == id }
    }
    let area = try record.areaId.flatMap { id in try service.store.areas().first { $0.id == id } }
    var estimate: Estimate?
    if let min = record.estimateMin, let likely = record.estimateLikely,
      let max = record.estimateMax
    {
      estimate = Estimate(min: min, likely: likely, max: max)
    }
    return TaskSummary(
      id: record.id, title: record.title, status: record.status, project: project?.name,
      area: area?.name, deferUntil: record.deferUntil, snoozedUntil: record.snoozedUntil,
      time: record.time, timedKind: record.time == nil ? nil : record.timedKind,
      deadline: record.deadline, estimate: estimate, waitingFor: record.waitingFor,
      followUp: record.followUp, resumeNote: record.resumeNote,
      inReminders: record.reminderID != nil)
  }

  private func summary(_ task: TaskItem) throws -> TaskSummary {
    guard let record = try service.store.task(id: task.id) else {
      throw TaskServiceError.notFound(task.id)
    }
    return try summary(record)
  }

  private func commitment(_ commitment: Commitment) -> CommitmentSummary {
    switch commitment {
    case .event(let event):
      CommitmentSummary(
        title: event.title, start: event.start, end: event.end,
        travelMinutes: event.travelMinutes, taskID: nil)
    case .appointment(let task):
      CommitmentSummary(
        title: task.title, start: task.time ?? task.createdAt, end: nil, travelMinutes: nil,
        taskID: task.id)
    }
  }

  private func nowResult(_ view: NowView) throws -> NowResult {
    var result = NowResult(
      kind: .nothing, task: nil, why: nil, commitment: nil, allDay: view.allDay.map(\.title),
      waiting: view.waiting.map(\.name), missed: try view.missed.map(summary))
    switch view.decision {
    case .nothing:
      result.why = "Nothing is eligible right now."
    case .commitment(let value):
      result.kind = .commitment
      result.commitment = commitment(value)
      result.why = "A fixed commitment takes over the Now view."
    case .task(let pick):
      result.kind = .task
      result.task = try summary(pick.task)
      switch pick.reason {
      case .cueDue: result.why = "Its cue time has come."
      case .starving:
        result.why = "Its project is below its share or has not been worked on for a while."
      case .planOrder(let work):
        result.why = "First in plan order for \(work ? "work hours" : "outside work hours")."
      }
    }
    return result
  }

  private func todayResult(_ view: TodayView) throws -> TodayResult {
    TodayResult(
      commitments: view.commitments.map(commitment), allDay: view.allDay.map(\.title),
      groups: try view.groups.map { group in
        TodayResult.Group(
          project: group.project?.name, area: group.area.name, starving: group.isStarving,
          tasks: try group.tasks.map(summary))
      })
  }
}

enum StatsRequestError: Error, CustomStringConvertible {
  case period
  var description: String { "Period must be week, month or year." }
}
