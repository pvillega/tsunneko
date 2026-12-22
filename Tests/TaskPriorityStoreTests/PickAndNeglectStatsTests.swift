import Foundation
import TaskPriorityCore
import Testing

@testable import TaskPriorityStore

extension StatsStoreTests {
  private func tracking() throws -> Store {
    let store = try seeded()
    try store.writer.write {
      try $0.execute(
        sql: "UPDATE statMeta SET value = ? WHERE key IN ('newEventsSince', 'pickActionsSince')",
        arguments: [date("2026-11-01T00:00:00Z")])
    }
    return store
  }

  @Test func pickActionsFollowTheShownTaskAndFirstSourcePerOutcome() throws {
    let store = try tracking()
    let now = date("2026-12-08T10:00:00Z")
    let project = Project(name: "Alpha", areaID: work.id, share: 0.5)
    try store.save(ProjectRecord(project, at: now), at: now)
    let cue = TaskItem(id: task, title: "Cue", areaID: work.id, createdAt: now, time: now)
    let destination = TaskItem(
      title: "Other", areaID: work.id, projectID: project.id, createdAt: now)
    try store.save(TaskRecord(destination, at: now), at: now)
    let context = EngineContext(
      now: now, calendar: .current, areas: [work], projects: [project], tasks: [cue, destination])
    let service = TaskService(store: store, reminders: FakeReminders())
    try service.from(.mcp).snooze(task, until: now, now: now.addingTimeInterval(-60))
    try store.recordPickShown(context.nowView().decision, at: now, config: config())
    _ = try service.from(.board).swap(to: project.id, context: context)
    try service.from(.now).snooze(task, until: now.addingTimeInterval(60), now: now)
    try service.from(.mcp).snooze(task, until: now.addingTimeInterval(90), now: now)
    try service.from(.now).setStatus(task, .inbox, now: now)
    try service.from(.inbox).setStatus(task, .dropped, now: now)
    try store.record(
      HistoryRecord(
        taskId: destination.id, projectId: project.id, kind: .pickShown, at: now, detail: "starving"
      ))
    try service.from(.today).complete(destination.id, now: now)
    let report = try store.statsReport(.week, config: config(), now: now)
    #expect(report.value("picks.shown") == 2)
    #expect(report.value("picks.cueDue.swappedAway") == 1)
    #expect(report.value("picks.starving.swappedAway") == 0)
    #expect(report.value("picks.source.board.swappedAway") == 1)
    #expect(report.value("picks.source.today.finished") == 1)
    #expect(report.value("picks.snoozed") == 1)
    #expect(report.value("picks.source.mcp.snoozed") == 0)
    #expect(report.value("picks.source.now.sentBack") == 1)
    #expect(report.value("picks.source.inbox.dropped") == 1)
    let csv = try store.statsCSV(config: config(), now: now)
    #expect(csv.contains(",picks.cueDue.swappedAway,all,,,1,count,"))
    #expect(csv.contains(",picks.source.now.snoozed,all,,,1,count,"))
    try service.setStatus(task, .next, now: now)
    let reopened = try store.statsReport(.week, config: config(), now: now)
    #expect(reopened.value("picks.dropped") == 0)
  }

  @Test func neglectAccruesAcrossMidnightAndRecoveryUsesTheWholeEpisode() throws {
    let store = try tracking()
    let project = Project(name: "Alpha", areaID: work.id, share: 0.5)
    let sunday = date("2026-12-06T23:00:00Z")
    let monday = date("2026-12-07T02:00:00Z")
    try store.save(ProjectRecord(project, at: sunday), at: sunday)
    func log(_ kind: HistoryRecord.Kind, _ at: Date) throws {
      try store.record(
        HistoryRecord(taskId: nil, projectId: project.id, kind: kind, at: at, utcOffset: 0))
    }
    // An earlier event outside any project doesn't hide the episode that follows.
    try store.record(
      HistoryRecord(
        taskId: nil, projectId: nil, kind: .captured, at: sunday.addingTimeInterval(-60),
        utcOffset: 0))
    try log(.projectStarving, sunday)
    let initial = try store.statsReport(
      .week, config: config(), now: sunday.addingTimeInterval(600))
    #expect(initial.value("projects.neglectedMinutes") == 10)
    #expect(initial.value("projects.recoveryMinutes.mean") == nil)
    let later = try store.statsReport(.week, config: config(), now: sunday.addingTimeInterval(900))
    #expect(later.value("projects.neglectedMinutes") == 15)
    let ongoing = try store.statsReport(.week, config: config(), now: monday)
    #expect(ongoing.value("projects.neglectedMinutes") == 120)
    #expect(ongoing.value("projects.starved") == 0)
    try log(.swapped, monday)
    try log(.projectRecovered, monday)
    try log(.projectStarving, monday.addingTimeInterval(600))
    try log(.projectRecovered, monday.addingTimeInterval(1800))
    let end = monday.addingTimeInterval(3600)
    let report = try store.statsReport(.week, config: config(), now: end)
    let rows = try store.statValues(report.period).filter {
      $0.group == .project && $0.groupID == project.id
    }
    #expect(rows.first { $0.metric == "projects.starved" }?.value == 1)
    #expect(rows.first { $0.metric == "projects.recovered" }?.value == 2)
    #expect(rows.first { $0.metric == "projects.swapped" }?.value == 1)
    #expect(rows.first { $0.metric == "projects.neglectedMinutes" }?.value == 140)
    #expect(rows.first { $0.metric == "projects.recoveryMinutes.mean" }?.value == 100)
    let csv = try store.statsCSV(config: config(), now: end)
    #expect(
      csv.contains(
        "week,2026-12-07,2026-12-13,projects.recoveryMinutes.mean,project,\(project.id),Alpha,100,minutes,"
      ))
    #expect(
      csv.contains(
        "day,2026-12-06,2026-12-06,projects.neglectedMinutes,project,\(project.id),Alpha,60,minutes,"
      ))
  }

  @Test func aRangeSeesAnEpisodeThatStartedBeforeItButNotOtherEarlierEvents() throws {
    let store = try tracking()
    let project = Project(name: "Alpha", areaID: work.id, share: 0.5)
    let start = date("2026-12-01T09:00:00Z")
    try store.save(ProjectRecord(project, at: start), at: start)
    try store.record(
      HistoryRecord(
        taskId: nil, projectId: project.id, kind: .projectStarving, at: start, utcOffset: 0))
    // Inside the day and a half read either side of the range, but outside the range.
    for (kind, at) in [
      (HistoryRecord.Kind.done, "2026-12-09T23:00:00Z"),
      (.projectRecovered, "2026-12-13T10:00:00Z"),
    ] {
      try store.record(
        HistoryRecord(taskId: task, projectId: project.id, kind: kind, at: date(at), utcOffset: 0))
    }
    let range = LocalDay(iso: "2026-12-10")!...LocalDay(iso: "2026-12-12")!
    let values = try store.statValues(range: range, config: config())
    func value(_ metric: String) -> Double? {
      values.first { $0.metric == metric && $0.group == .all }?.value
    }
    #expect(value("projects.neglectedMinutes") == 4320)
    #expect(value("projects.recovered") == 0)
    #expect(value("tasks.done") == 0)
  }

  @Test func anEpisodeThatEndedBeforeTheRangeAddsNoNeglect() throws {
    let store = try tracking()
    let project = Project(name: "Alpha", areaID: work.id, share: 0.5)
    let start = date("2026-12-01T09:00:00Z")
    try store.save(ProjectRecord(project, at: start), at: start)
    for (kind, at) in [
      (HistoryRecord.Kind.projectStarving, "2026-12-08T09:00:00Z"),
      (.projectRecovered, "2026-12-09T20:00:00Z"),
    ] {
      try store.record(
        HistoryRecord(taskId: nil, projectId: project.id, kind: kind, at: date(at), utcOffset: 0))
    }
    let range = LocalDay(iso: "2026-12-10")!...LocalDay(iso: "2026-12-12")!
    let values = try store.statValues(range: range, config: config())
    #expect(
      values.first { $0.metric == "projects.neglectedMinutes" && $0.group == .all }?.value == 0)
  }
}
