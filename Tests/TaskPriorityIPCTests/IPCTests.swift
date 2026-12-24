import Foundation
import TaskPriorityCore
import TaskPriorityStore
import Testing

@testable import TaskPriorityIPC

/// Reminders in memory, like the store tests' fake.
final class FakeReminders: ReminderWriter, @unchecked Sendable {
  var items: [String: (title: String, listID: String, completed: Bool)] = [:]
  var lists: [String: String] = [:]
  private var next = 0

  func createReminder(title: String, notes: String, listID: String) throws -> String {
    next += 1
    items["R\(next)"] = (title, listID, false)
    return "R\(next)"
  }
  func updateReminder(id: String, title: String?, notes: String?, listID: String?) throws {
    if let title { items[id]!.title = title }
    if let listID { items[id]!.listID = listID }
  }
  func setCompleted(id: String, _ completed: Bool) throws { items[id]!.completed = completed }
  func stopRepeating(id: String) throws {}
  func createList(title: String) throws -> String {
    next += 1
    lists["L\(next)"] = title
    return "L\(next)"
  }
}

final class Counter: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  func bump() { lock.withLock { count += 1 } }
  var value: Int { lock.withLock { count } }
}

/// The app's side and tp-mcp's side over a real Unix socket, with an in-memory store.
@Suite(.serialized) struct IPCTests {
  let now = Date(timeIntervalSince1970: 1_797_000_000)
  let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }()
  let work = Area(name: "Work", kind: .work, weeklyHours: 40)
  let alpha: Project
  let reminders = FakeReminders()
  let changes = Counter()
  let store: Store
  let directory: URL
  let server: IPCServer
  let client: IPCClient

  init() throws {
    alpha = Project(name: "Alpha", areaID: work.id, share: 0.5)
    store = try Store.inMemory()
    // Estimate answers are tracked from before the fixed test clock.
    try store.writer.write {
      try $0.execute(
        sql: "UPDATE statMeta SET value = ? WHERE key = 'estimatesSince'",
        arguments: [Date(timeIntervalSince1970: 1_790_000_000)])
    }
    try store.save(AreaRecord(work, at: now), at: now)
    try store.save(ProjectRecord(alpha, at: now), at: now)
    let service = TaskService(store: store, reminders: reminders)
    let (store, calendar, now, changes) = (store, calendar, now, changes)
    let handler = IPCHandler(
      service: service,
      engineContext: { now in
        try store.engineContext(
          now: now, calendar: calendar,
          workHours: [.weekly(weekdays: Set(1...7), startMinute: 0, endMinute: 24 * 60)],
          events: [])
      },
      changed: { changes.bump() }, calendar: calendar, clock: { now })
    directory = URL(fileURLWithPath: "/tmp").appendingPathComponent(
      "tp-ipc-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let path = directory.appendingPathComponent(IPCSocket.fileName).path
    server = IPCServer(path: path, handler: handler)
    try server.start()
    client = IPCClient(path: path, timeoutSeconds: 5)
  }

  func cleanUp() {
    server.stop()
    try? FileManager.default.removeItem(at: directory)
  }

  @Test func completeWithFeedbackReachesStatsOverTheSocket() throws {
    defer { cleanUp() }
    guard case .tasks(let captured) = try client.send(.capture(text: "Draft spec #alpha")),
      let id = captured.first?.id,
      case .task = try client.send(
        .clarify(
          ClarifyRequest(
            id: id, title: "Draft spec", outcome: .next,
            estimate: Estimate(min: 10, likely: 30, max: 45)))),
      case .task = try client.send(.complete(id: id, feedback: .aboutRight)),
      case .stats(let stats) = try client.send(.stats(StatsRequest(period: .week)))
    else {
      Issue.record("Could not complete and read stats")
      return
    }
    #expect(stats.metrics.first { $0.id == "estimates.from16To60.aboutRight" }?.value == 100)
    #expect(stats.metrics.first { $0.id == "estimates.coverage" }?.value == 100)
    #expect(stats.metrics.first { $0.id == "time.doneInInbox.median" }?.value == 0)
    #expect(stats.metrics.first { $0.id == "time.asNext.median" }?.value == 0)
    #expect(stats.metrics.first { $0.id == "inbox.zeroDays" }?.value == 1)
  }

  @Test func captureClarifyNowCompleteOverTheSocket() throws {
    defer { cleanUp() }
    guard case .tasks(let captured) = try client.send(.capture(text: "draft spec #alpha\nCall Ana"))
    else {
      Issue.record("capture failed")
      return
    }
    #expect(captured.map(\.title) == ["draft spec", "Call Ana"])
    #expect(captured[0].project == "Alpha" && captured[0].status == .inbox)
    #expect(!captured[0].inReminders && reminders.items.isEmpty)

    // Nothing is clarified yet, so there is nothing to pick.
    guard case .now(let empty) = try client.send(.now) else {
      Issue.record("now")
      return
    }
    #expect(empty.kind == .nothing)

    let answer = ClarifyRequest(
      id: captured[0].id, title: "Draft the spec outline", outcome: .next,
      estimate: Estimate(min: 30, likely: 60, max: 120))
    guard case .task(let clarified) = try client.send(.clarify(answer)) else {
      Issue.record("clarify failed")
      return
    }
    // The project parsed at capture is kept; the reminder goes in the project's list.
    #expect(clarified.project == "Alpha" && clarified.area == "Work" && clarified.status == .next)
    #expect(reminders.items.values.map(\.title) == ["Draft the spec outline"])
    #expect(reminders.lists[reminders.items.values.first!.listID] == "Alpha · Tsunneko")

    guard case .now(let pick) = try client.send(.now) else {
      Issue.record("now")
      return
    }
    #expect(pick.kind == .task && pick.task?.id == captured[0].id && pick.why != nil)

    guard case .list(let listed) = try client.send(.list(ListRequest())) else {
      Issue.record("list")
      return
    }
    #expect(listed.tasks.map(\.title).sorted() == ["Call Ana", "Draft the spec outline"])
    #expect(listed.projects.map(\.name) == ["Alpha"] && listed.areas == ["Work"])

    guard case .task(let done) = try client.send(.complete(id: captured[0].id)) else {
      Issue.record("complete")
      return
    }
    #expect(done.status == .done && reminders.items.values.first!.completed)
    #expect(changes.value == 3)  // capture, clarify, complete; reads change nothing

    // A second Done over MCP (or the UI and MCP at once) is not a second completion.
    guard case .task = try client.send(.complete(id: captured[0].id)) else {
      Issue.record("complete again")
      return
    }
    #expect(try store.history(since: .distantPast).filter { $0.kind == .done }.count == 1)
  }

  @Test func errorsComeBackAsFailures() throws {
    defer { cleanUp() }
    let missing = UUID()
    #expect(try client.send(.complete(id: missing)) == .failure("No task with id \(missing)."))
    guard case .tasks(let items) = try client.send(.capture(text: "Call Ana")) else {
      Issue.record("capture")
      return
    }
    let unknown = ClarifyRequest(id: items[0].id, outcome: .next, project: "Nope")
    guard case .failure(let message) = try client.send(.clarify(unknown)) else {
      Issue.record("expected a failure")
      return
    }
    #expect(message.contains("No project named Nope") && message.contains("Alpha"))
    // Snoozing needs a preset or a time; a preset resolves against the injected clock.
    guard case .failure = try client.send(.snooze(SnoozeRequest(id: items[0].id))) else {
      Issue.record("expected a failure")
      return
    }
    guard
      case .task(let snoozed) = try client.send(
        .snooze(SnoozeRequest(id: items[0].id, preset: "oneHour", resumeNote: "dial in")))
    else {
      Issue.record("snooze")
      return
    }
    #expect(snoozed.snoozedUntil == now.addingTimeInterval(3600))
    #expect(snoozed.resumeNote == "dial in")
    #expect(reminders.items.isEmpty)
  }

  @Test func estimatesOverAWeekAreRefused() throws {
    defer { cleanUp() }
    guard case .tasks(let items) = try client.send(.capture(text: "Draft spec #alpha")) else {
      Issue.record("capture")
      return
    }
    let week = 7 * 24 * 60
    let huge = ClarifyRequest(
      id: items[0].id, outcome: .next, estimate: Estimate(min: 0, likely: 60, max: week + 1))
    guard case .failure(let message) = try client.send(.clarify(huge)) else {
      Issue.record("expected a failure")
      return
    }
    #expect(message.contains("at most \(week) minutes"))
    #expect(try store.task(id: items[0].id)?.status == .inbox)
    let longest = ClarifyRequest(
      id: items[0].id, outcome: .next, estimate: Estimate(min: 0, likely: 60, max: week))
    guard case .task = try client.send(.clarify(longest)) else {
      Issue.record("a week is allowed")
      return
    }
  }

  @Test func datesMoreThanTenYearsAwayAreRefused() throws {
    defer { cleanUp() }
    guard case .tasks(let items) = try client.send(.capture(text: "Draft spec #alpha")) else {
      Issue.record("capture")
      return
    }
    let id = items[0].id
    let ancient = calendar.date(from: DateComponents(year: 1900, month: 1, day: 1))!
    let farOff = calendar.date(
      byAdding: .day, value: 1, to: calendar.date(byAdding: .year, value: 10, to: now)!)!
    let requests: [(String, IPCRequest)] = [
      ("deadline", .clarify(ClarifyRequest(id: id, outcome: .next, deadline: ancient))),
      ("time", .clarify(ClarifyRequest(id: id, outcome: .next, time: farOff))),
      ("deferUntil", .clarify(ClarifyRequest(id: id, outcome: .next, deferUntil: ancient))),
      (
        "followUp",
        .clarify(ClarifyRequest(id: id, outcome: .waiting, waitingFor: "Ana", followUp: ancient))
      ),
      ("until", .snooze(SnoozeRequest(id: id, until: farOff))),
    ]
    for (field, request) in requests {
      guard case .failure(let message) = try client.send(request) else {
        Issue.record("\(field) should be refused")
        continue
      }
      #expect(message.contains(field) && message.contains("10 years"))
    }
    let task = try #require(try store.task(id: id))
    #expect(task.status == .inbox && task.deadline == nil && task.snoozedUntil == nil)
    // Nine years ahead is still a date someone might plan for.
    let nineYears = calendar.date(byAdding: .year, value: 9, to: now)!
    guard
      case .task(let clarified) = try client.send(
        .clarify(ClarifyRequest(id: id, outcome: .next, deadline: nineYears)))
    else {
      Issue.record("nine years is allowed")
      return
    }
    #expect(clarified.deadline == nineYears)
  }

  @Test func captureAndTitlesAreBounded() throws {
    defer { cleanUp() }
    let flood = Array(repeating: "a", count: 51).joined(separator: "\n")
    guard case .failure(let message) = try client.send(.capture(text: flood)) else {
      Issue.record("51 lines were captured")
      return
    }
    #expect(message.contains("at most 50 lines"))
    let long = String(repeating: "b", count: 16 * 1024 + 1)
    guard case .failure = try client.send(.capture(text: long)) else {
      Issue.record("more than 16 KB was captured")
      return
    }
    #expect(try store.tasks(statuses: [.inbox]).isEmpty)
    let fifty = Array(repeating: "c", count: 50).joined(separator: "\n")
    guard case .tasks(let items) = try client.send(.capture(text: fifty)) else {
      Issue.record("50 lines are allowed")
      return
    }
    #expect(items.count == 50)
    let renamed = ClarifyRequest(
      id: items[0].id, title: String(repeating: "d", count: 501), outcome: .next)
    guard case .failure = try client.send(.clarify(renamed)) else {
      Issue.record("a 501-character title was saved")
      return
    }
    #expect(try store.task(id: items[0].id)?.title == "c")
  }

  @Test func statusOverTheSocketRefusesDoneAndInbox() throws {
    defer { cleanUp() }
    guard case .tasks(let items) = try client.send(.capture(text: "Draft spec #alpha")),
      case .task = try client.send(.clarify(ClarifyRequest(id: items[0].id, outcome: .next)))
    else {
      Issue.record("capture and clarify")
      return
    }
    let refusal = IPCResponse.failure(
      "\(IPCError.badMessage("status must be next, waiting, someday or dropped."))")
    #expect(try client.send(.status(id: items[0].id, status: .done)) == refusal)
    #expect(try client.send(.status(id: items[0].id, status: .inbox)) == refusal)
    #expect(try store.task(id: items[0].id)?.status == .next)
    #expect(try store.history(since: .distantPast).filter { $0.kind == .done }.isEmpty)
  }

  @Test func clarifyWithAnAreaAndNoProjectLeavesTheProject() throws {
    defer { cleanUp() }
    guard case .tasks(let items) = try client.send(.capture(text: "Draft spec #alpha")) else {
      Issue.record("capture")
      return
    }
    #expect(items[0].project == "Alpha")
    guard
      case .task(let clarified) = try client.send(
        .clarify(ClarifyRequest(id: items[0].id, outcome: .next, area: "Work")))
    else {
      Issue.record("clarify")
      return
    }
    #expect(clarified.project == nil && clarified.area == "Work")
    #expect(try store.task(id: items[0].id)?.projectId == nil)
  }

  @Test func handlerFollowsTheSystemCalendarByDefault() throws {
    defer { cleanUp() }
    let handler = IPCHandler(
      service: TaskService(store: store, reminders: reminders),
      engineContext: { _ in throw CancellationError() })
    #expect(handler.calendar == Calendar.autoupdatingCurrent)
  }

  @Test func serverKeepsAcceptingAfterAFailedAccept() throws {
    defer { cleanUp() }
    let path = directory.appendingPathComponent("retry.sock").path
    let retrying = IPCServer(path: path, handler: server.handler)
    let failures = Counter()
    retrying.acceptConnection = { fd in
      failures.bump()
      switch failures.value {
      case 1:
        errno = EMFILE
        return -1
      case 2:
        errno = ECONNABORTED
        return -1
      default: return accept(fd, nil, nil)
      }
    }
    try retrying.start()
    defer { retrying.stop() }
    guard case .now = try IPCClient(path: path, timeoutSeconds: 5).send(.now) else {
      Issue.record("now")
      return
    }
    #expect(failures.value >= 3)
  }

  @Test func socketIsPrivateAndClientSeesWhenTheAppIsNotRunning() throws {
    defer { cleanUp() }
    let attributes = try FileManager.default.attributesOfItem(atPath: server.path)
    #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    server.stop()
    #expect(!FileManager.default.fileExists(atPath: server.path))
    #expect(throws: IPCError.notRunning(server.path)) { try client.send(.now) }
  }

  @Test func datesAcceptLocalAndOffsetForms() throws {
    let request = try IPCCoding.decoder().decode(
      SnoozeRequest.self,
      from: Data(#"{"id":"\#(UUID().uuidString)","until":"2026-12-07T09:30+01:00"}"#.utf8))
    #expect(request.until == Date(timeIntervalSince1970: 1_796_632_200))
    #expect(IPCCoding.parseDate("2026-12-07T09:30") != nil)
    #expect(IPCCoding.parseDate("next tuesday") == nil)
  }
}

@Suite struct GoalsToolTests {
  @Test func goalsListActiveFirstWithServingProjectsHoursAndLatestCheckIn() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = 2
    // Wednesday 9 Dec 2026; the week started Monday 7 Dec.
    let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12))!
    let store = try Store.inMemory()
    let home = Area(name: "Home", kind: .personal, weeklyHours: 10)
    let vision = Goal(name: "Own a house", areaID: home.id, horizon: .longTerm)
    let fit = Goal(
      name: "Run a half marathon", doneWhen: "Finish under 2 h", why: "Feel strong at 50",
      areaID: home.id, horizon: .thisYear, targetYear: 2026)
    let old = Goal(name: "Old aim", areaID: home.id, horizon: .thisYear, status: .dropped)
    let training = Project(name: "Training plan", areaID: home.id, share: 0.5, goalID: fit.id)
    let other = Project(name: "Garden", areaID: home.id, share: 0.5)
    try store.save(AreaRecord(home, at: now), at: now)
    for goal in [old, vision, fit] { try store.save(GoalRecord(goal, at: now), at: now) }
    for project in [training, other] { try store.save(ProjectRecord(project, at: now), at: now) }
    let lastWeek = now.addingTimeInterval(-7 * 86400)
    for (project, at, minutes) in [(training, now, 45), (training, lastWeek, 90), (other, now, 30)]
    {
      try store.record(
        HistoryRecord(taskId: nil, projectId: project.id, kind: .worked, at: at, minutes: minutes))
    }
    try store.record(GoalCheckIn(goalID: fit.id, rating: .slow, at: lastWeek))
    try store.record(GoalCheckIn(goalID: fit.id, rating: .onTrack, note: "10 km done", at: now))

    let handler = IPCHandler(
      service: TaskService(store: store, reminders: FakeReminders()),
      engineContext: { _ in throw IPCError.badMessage("unused") }, calendar: calendar,
      clock: { now })
    guard case .goals(let goals) = handler.handle(.goals) else {
      Issue.record("goals failed")
      return
    }
    #expect(goals.map(\.name) == ["Run a half marathon", "Own a house", "Old aim"])
    #expect(goals[0].projects.map(\.name) == ["Training plan"] && goals[0].area == "Home")
    // Only this week's minutes on serving projects: not last week's 90, not Garden's 30.
    #expect(goals[0].minutesThisWeek == 45)
    #expect(
      goals[0].latestCheckIn?.rating == .onTrack && goals[0].latestCheckIn?.note == "10 km done")
    #expect(goals[1].projects.isEmpty && goals[1].latestCheckIn == nil)

    // The answer survives the socket's JSON coding.
    let data = try IPCCoding.encoder().encode(IPCResponse.goals(goals))
    let decoded = try IPCCoding.decoder().decode(IPCResponse.self, from: data)
    guard case .goals(let back) = decoded else {
      Issue.record("decode")
      return
    }
    #expect(back.map(\.name) == goals.map(\.name) && back[0].horizon == .thisYear)
  }
}

@Suite struct StatsToolTests {
  @Test func taskGroupsCompareRecordedLinksAndExcludeMerges() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = 2
    let now = ISO8601DateFormatter().date(from: "2026-12-14T12:00:00Z")!
    let last = now.addingTimeInterval(-7 * 86400)
    let store = try Store.inMemory()
    let area = Area(name: "Work", kind: .work, weeklyHours: 40)
    let goal = Goal(name: "Launch", areaID: area.id, horizon: .thisYear)
    let project = Project(name: "Build", areaID: area.id, share: 1, goalID: goal.id)
    try store.save(AreaRecord(area, at: last), at: last)
    try store.save(GoalRecord(goal, at: last), at: last)
    try store.save(ProjectRecord(project, at: last), at: last)
    for (kind, at, detail) in [
      (HistoryRecord.Kind.done, last, ""), (.dropped, now, ""),
      (.dropped, now.addingTimeInterval(-1), "merged into another task"),
    ] {
      try store.record(
        HistoryRecord(
          taskId: nil, projectId: project.id, kind: kind, at: at, detail: detail, utcOffset: 0))
    }
    let handler = IPCHandler(
      service: TaskService(store: store, reminders: FakeReminders()),
      engineContext: { _ in throw IPCError.badMessage("unused") }, calendar: calendar,
      clock: { now })
    guard case .stats(let stats) = handler.handle(.stats(StatsRequest(period: .week))) else {
      Issue.record("stats failed")
      return
    }
    let groups = try #require(stats.groups)
    #expect(groups.map(\.id) == [area.id, project.id, goal.id])
    #expect(stats.metrics.first { $0.id == "tasks.merged" }?.value == 1)
    let config = StatsConfig(
      calendar: StatsCalendar(firstWeekday: 2, yearStart: .newYear), timeZone: calendar.timeZone)
    let csv = try store.statsCSV(config: config, now: now)
    for group in groups {
      let done = try #require(group.metrics.first { $0.id == "tasks.done" })
      let dropped = try #require(group.metrics.first { $0.id == "tasks.dropped" })
      #expect(done.value == 0 && done.previous == 1)
      #expect(dropped.value == 1 && dropped.previous == 0)
      let name = try #require(
        [area.id: area.name, project.id: project.name, goal.id: goal.name][group.id])
      #expect(group.name == (group.id == goal.id ? nil : name))
      #expect(
        csv.contains(
          "week,2026-12-14,2026-12-20,tasks.dropped,\(group.kind.rawValue),\(group.id),\(name),1,count,true"
        ))
    }
    let old = try store.statsReport(.week, offset: -1, config: config, now: now)
    #expect(old.groups.first?.previousValues["tasks.done"] == nil)
  }

  @Test func lastMonthsWeeklyReviewLeavesOutAReviewInTheWeekStillUnderWay() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = 2
    let date = { (month: Int, day: Int) in
      calendar.date(
        from: DateComponents(year: month == 12 ? 2026 : 2027, month: month, day: day, hour: 10))!
    }
    let store = try Store.inMemory()
    // Monday weeks: reviews on Monday 21 Dec and on Friday 1 Jan, in the week of 28 Dec.
    for at in [date(12, 21), date(1, 1)] {
      try store.logRitual(.weeklyReview, trigger: at, outcome: .done, at: at)
    }
    for now in [date(1, 1), date(1, 4)] {
      let handler = IPCHandler(
        service: TaskService(store: store, reminders: FakeReminders()),
        engineContext: { _ in throw IPCError.badMessage("unused") }, calendar: calendar,
        clock: { now })
      guard
        case .stats(let december) = handler.handle(
          .stats(StatsRequest(period: .month, offset: -1))),
        case .stats(let january) = handler.handle(.stats(StatsRequest(period: .month)))
      else {
        Issue.record("stats failed")
        return
      }
      let id = "streak.weeklyReview.current"
      #expect(december.metrics.first { $0.id == id }?.value == 1)
      // January stands at today: on 1 Jan the week under way counts once its review is done.
      #expect(january.metrics.first { $0.id == id }?.value == 2)
    }
  }

  @Test func statsCompareSoFarWithTheSamePointLastWeek() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = 2
    let date = { (day: Int, hour: Int) in
      calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }
    // Wednesday 16 Dec 2026 at noon; last week's Wednesday was 9 Dec.
    let now = date(16, 12)
    let store = try Store.inMemory()
    // Last week: Monday, Wednesday morning, and Thursday, after the same point.
    for at in [date(7, 10), date(9, 10), date(10, 10), date(14, 10)] {
      try store.record(HistoryRecord(taskId: nil, projectId: nil, kind: .done, at: at))
    }
    let handler = IPCHandler(
      service: TaskService(store: store, reminders: FakeReminders()),
      engineContext: { _ in throw IPCError.badMessage("unused") }, calendar: calendar,
      clock: { now })
    guard case .stats(let stats) = handler.handle(.stats(StatsRequest(period: .week))) else {
      Issue.record("stats failed")
      return
    }
    let done = try #require(stats.metrics.first { $0.id == "tasks.done" })
    #expect(stats.start == "2026-12-14" && stats.end == "2026-12-20" && !stats.finished)
    #expect(stats.comparedWith == "2026-12-07/2026-12-09")
    #expect(done.value == 1 && done.previous == 2)
    // Tuesday 8 used the week's net, Friday 11 broke the run of 3, and Tuesday 15's miss on a
    // new net ended the chance to heal it. Last Wednesday the run stood at 2.
    let run = try #require(stats.metrics.first { $0.id == "streak.taskDone.current" })
    let best = try #require(stats.metrics.first { $0.id == "streak.taskDone.best" })
    #expect(run.unit == "days" && run.value == 1 && run.previous == 2)
    #expect(best.value == 3 && best.previous == 2)
    // A streak failure leaves the streaks out, as on the Stats page, and keeps the rest.
    var failing = handler
    failing.streaks = { _ in throw IPCError.badMessage("no calendar") }
    guard case .stats(let partial) = failing.handle(.stats(StatsRequest(period: .week))) else {
      Issue.record("stats failed when streaks failed")
      return
    }
    #expect(partial.metrics.first { $0.id == "tasks.done" }?.value == 1)
    #expect(!partial.metrics.contains { $0.id.hasPrefix("streak.") })

    // The previous week has ended, so it compares with the whole week before.
    guard
      case .stats(let last) = handler.handle(.stats(StatsRequest(period: .week, offset: -1)))
    else {
      Issue.record("stats failed")
      return
    }
    #expect(last.finished && last.metrics.first { $0.id == "tasks.done" }?.value == 3)

    guard case .failure = handler.handle(.stats(StatsRequest(period: .day))) else {
      Issue.record("day is not a stats period for MCP")
      return
    }
  }
}
