import Foundation
import GRDB
import TaskPriorityCore
import Testing

@testable import TaskPriorityStore

@Suite struct StatsStoreTests {
  let utc = TimeZone(identifier: "UTC")!
  let work = Area(name: "Work", kind: .work, weeklyHours: 40)
  let task = UUID()

  func config(yearStart: MonthDay = .newYear) -> StatsConfig {
    StatsConfig(calendar: StatsCalendar(firstWeekday: 2, yearStart: yearStart), timeZone: utc)
  }

  func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

  func seeded() throws -> Store {
    let store = try Store.inMemory()
    let now = date("2026-12-01T09:00:00Z")
    try store.save(AreaRecord(work, at: now), at: now)
    var record = TaskRecord(inbox: "Write report", at: now)
    record.id = task
    record.areaId = work.id
    record.status = .next
    try store.save(record, at: now)
    return store
  }

  func done(_ store: Store, _ period: StatPeriod) throws -> Double? {
    try store.statValues(period).first { $0.metric == "tasks.done" && $0.group == .all }?.value
  }

  @Test func migrationPreservesKnownEstimatesWithoutInventingRanges() throws {
    let db = try DatabaseQueue()
    try Schema.migrator.migrate(db, upTo: "v6: stats")
    let now = date("2026-12-08T10:00:00Z")
    try db.write { db in
      for minutes in [0, 35] {
        try db.execute(
          sql: "INSERT INTO history (id, kind, at, minutes) VALUES (?, 'done', ?, ?)",
          arguments: [UUID(), now, minutes])
      }
      for date in [now, now.addingTimeInterval(-86400)] {
        try db.execute(
          sql: """
            INSERT INTO history (id, kind, at, minutes, detail)
            VALUES (?, 'done', ?, 0, 'completed in Reminders')
            """, arguments: [UUID(), date])
      }
    }
    let store = try Store(writer: db)
    let report = try store.statsReport(.day, config: config(), now: now)
    #expect(report.value("estimates.coverage") == 50)
    #expect(report.value("estimates.missing") == 1)
    #expect(report.value("estimates.width.mean") == nil)
    #expect(report.value("estimates.unknown") == 1)
    let unknown = try store.statsReport(.day, offset: -1, config: config(), now: now)
    #expect(unknown.value("estimates.coverage") == nil)
    #expect(unknown.value("estimates.missing") == 0)
    #expect(unknown.value("estimates.unknown") == 1)
  }

  @Test func feedbackUpdatesTheOriginalDoneUntilReopened() throws {
    let store = try seeded()
    let service = TaskService(store: store, reminders: FakeReminders())
    let now = date("2026-12-08T10:00:00Z")
    let later = now.addingTimeInterval(86400)
    var record = try #require(try store.task(id: task))
    record.estimateMin = 0
    record.estimateLikely = 15
    record.estimateMax = 40
    try store.save(record, at: now)
    let first = UUID()
    var completed = try service.complete(task, now: now, completionID: first)
    completed.estimateLikely = 90
    completed.estimateMax = 120
    try store.save(completed, at: later)
    func report() throws -> StatsReport {
      try store.statsReport(.day, offset: -1, config: config(), now: later)
    }
    #expect(try report().value("estimates.width.mean") == 40)
    try service.recordEstimateFeedback(.shorter, completionID: first)
    #expect(try report().value("estimates.upTo15.shorter") == 100)
    try service.recordEstimateFeedback(.longer, completionID: first)
    let edited = try report()
    #expect(edited.value("estimates.upTo15.answered") == 1)
    #expect(edited.value("estimates.upTo15.shorter") == 0)
    #expect(edited.value("estimates.upTo15.longer") == 100)
    try service.setStatus(task, .next, now: later)
    #expect(throws: TaskServiceError.feedbackUnavailable) {
      try service.recordEstimateFeedback(.aboutRight, completionID: first)
    }
    #expect(try report().value("estimates.upTo15.answered") == 0)
    #expect(try report().value("estimates.coverage") == nil)
    let second = UUID()
    try service.complete(task, now: later, completionID: second)
    // The first prompt outlived the reopen and a second Done.
    #expect(throws: TaskServiceError.feedbackUnavailable) {
      try service.recordEstimateFeedback(.shorter, completionID: first)
    }
    let unanswered = try store.statsReport(.day, config: config(), now: later)
    #expect(unanswered.value("estimates.over60.answered") == 0)
    try service.recordEstimateFeedback(.aboutRight, completionID: second)
    let current = try store.statsReport(.day, config: config(), now: later)
    #expect(current.value("estimates.over60.aboutRight") == 100)
    #expect(
      try store.history(since: now).filter { $0.kind == .done }.compactMap(\.feedback).count == 2)
  }

  @Test func feedbackRequiresAnEstimateAndAnAppCompletion() throws {
    let store = try seeded()
    let service = TaskService(store: store, reminders: FakeReminders())
    let now = date("2026-12-08T10:00:00Z")
    #expect(throws: TaskServiceError.feedbackUnavailable) {
      try service.complete(task, now: now, feedback: .longer)
    }
    #expect(try store.task(id: task)?.status == .next)
    let completionID = UUID()
    var record = try service.complete(task, now: now, completionID: completionID)
    record.estimateLikely = 20
    record.estimateMin = 10
    record.estimateMax = 25
    record.status = .next
    record.reminderID = "R1"
    try store.save(record, at: now)
    #expect(throws: TaskServiceError.feedbackUnavailable) {
      try service.recordEstimateFeedback(.longer, completionID: completionID)
    }
    let result = try store.reconcile(
      reminders: [
        ReminderEntry(id: "R1", listID: "L1", title: record.title, isCompleted: true)
      ], roles: [:], projectAreas: [:], now: now)
    try store.apply(result, at: now)
    let reminderDone = try #require(result.history.first { $0.kind == .done })
    #expect(throws: TaskServiceError.feedbackUnavailable) {
      try service.recordEstimateFeedback(.shorter, completionID: reminderDone.id)
    }
    let report = try store.statsReport(.day, config: config(), now: now)
    #expect(report.value("estimates.missing") == 1)
    #expect(report.value("estimates.coverage") == 50)
    #expect(report.value("estimates.width.mean") == 15)
    #expect(report.value("estimates.from16To60.answered") == 0)
  }

  @Test func reopeningCancelsTheDoneAndBackdatedEventsLandInTheirOwnWeek() throws {
    let store = try seeded()
    let config = config()
    let thisWeek = config.calendar.period(.week, containing: LocalDay(iso: "2026-12-07")!)
    let lastWeek = config.calendar.previous(thisWeek)
    try store.record(
      HistoryRecord(taskId: task, projectId: nil, kind: .done, at: date("2026-12-08T10:00:00Z")))
    try store.refreshStats(config, now: date("2026-12-09T10:00:00Z"))
    #expect(try done(store, thisWeek) == 1)

    // Reopened the next day: no longer counts, without a rebuild.
    try store.record(
      HistoryRecord(taskId: task, projectId: nil, kind: .reopened, at: date("2026-12-09T11:00:00Z"))
    )
    try store.refreshStats(config, now: date("2026-12-09T12:00:00Z"))
    #expect(try done(store, thisWeek) == 0)

    // A completion found in Reminders now, but done last week, updates last week only.
    try store.record(
      HistoryRecord(taskId: task, projectId: nil, kind: .done, at: date("2026-12-03T18:00:00Z")))
    try store.refreshStats(config, now: date("2026-12-09T13:00:00Z"))
    #expect(try done(store, lastWeek) == 1)
    #expect(try done(store, thisWeek) == 0)
    // The area is filled in from the task when the row is written.
    let byArea = try store.statValues(lastWeek).first {
      $0.metric == "tasks.done" && $0.group == .area
    }
    #expect(byArea?.groupID == work.id)
  }

  @Test func changingTheAnnualReviewDateRebuildsYears() throws {
    let store = try seeded()
    try store.record(
      HistoryRecord(taskId: task, projectId: nil, kind: .done, at: date("2026-12-08T10:00:00Z")))
    let now = date("2026-12-09T10:00:00Z")
    let january = config()
    try store.refreshStats(january, now: now)
    let september = config(yearStart: MonthDay(month: 9, day: 1))
    try store.refreshStats(september, now: now)
    let year = september.calendar.period(.year, containing: LocalDay(iso: "2026-12-08")!)
    #expect(year.start == LocalDay(iso: "2026-09-01"))
    #expect(try done(store, year) == 1)
    // The old 1 January year rows are gone.
    let old = january.calendar.period(.year, containing: LocalDay(iso: "2026-12-08")!)
    #expect(try store.statValues(old).isEmpty)
  }

  @Test func csvKeepsItsHeaderAndMarksOpenPeriodsPartial() throws {
    let store = try seeded()
    try store.record(
      HistoryRecord(taskId: task, projectId: nil, kind: .done, at: date("2026-12-08T10:00:00Z")))
    let csv = try store.statsCSV(config: config(), now: date("2026-12-09T10:00:00Z"))
    let lines = csv.dropFirst().components(separatedBy: "\r\n")
    // Columns are only ever added at the end; old files and scripts depend on this order.
    #expect(lines[0] == "period,start,end,metric,group,group_id,group_name,value,unit,partial")
    #expect(lines.contains("week,2026-12-07,2026-12-13,tasks.done,all,,,1,count,true"))
    #expect(lines.contains("day,2026-12-08,2026-12-08,tasks.done,all,,,1,count,false"))
    #expect(
      lines.contains(
        "week,2026-12-07,2026-12-13,tasks.done,area,\(work.id.uuidString),Work,1,count,true"))
    #expect(csv.hasPrefix("\u{FEFF}"))
  }
}
