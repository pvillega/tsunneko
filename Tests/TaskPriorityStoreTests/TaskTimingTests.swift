import Foundation
import GRDB
import TaskPriorityCore
import Testing

@testable import TaskPriorityStore

@Suite struct TaskTimingTests {
  let config = StatsConfig(
    calendar: StatsCalendar(firstWeekday: 2, yearStart: .newYear), timeZone: .current)

  func day(_ number: Int) -> Date {
    Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: number, hour: 12))!
  }

  @Test func oldTasksHaveNoStageTimesAndBackdatedCompletionsStopAtDone() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v9: unknown estimates by row")
    let old = TaskRecord(inbox: "Existing", at: day(1))
    try queue.write { try old.insert($0) }
    let store = try Store(writer: queue)
    try store.record(HistoryRecord(done: old, at: day(8)))
    let before = try store.statsReport(.week, config: config, now: day(8))
    #expect(before.value("time.toDone.median") == 7)
    #expect(before.value("time.asNext.median") == nil)
    var item = TaskRecord(inbox: "Imported", at: day(8))
    item.status = .next
    try store.save(item, at: day(8))
    item.status = .done
    try store.save(item, at: day(12))
    try store.record(HistoryRecord(done: item, at: day(10), detail: "completed in Reminders"))
    let after = try store.statsReport(.year, config: config, now: day(12))
    #expect(after.value("time.toDone.median") == 4.5)
    #expect(after.value("time.doneInInbox.median") == 0)
    #expect(after.value("time.asNext.median") == 2)
  }

  @Test func refillsChangeTheLastSizeWithoutErasingAnEmptyDay() throws {
    let store = try Store.inMemory()
    let service = TaskService(store: store, reminders: FakeReminders())
    let now = day(8)
    for _ in 0..<2 {
      let item = try service.capture("Idea", calendar: .current, now: now)[0]
      try service.clarify(item.id, Clarification(title: "Idea", outcome: .someday), now: now)
      let empty = try store.statsReport(.week, config: config, now: now)
      #expect(empty.value("inbox.zeroDays") == 1)
      #expect(empty.value("inbox.size.end") == 0)
    }
    try service.capture("A\nB", calendar: .current, now: now)
    let refilled = try store.statsReport(.week, config: config, now: now)
    #expect(refilled.value("inbox.size.end") == 2)
    #expect(refilled.value("inbox.zeroDays") == 1)
    let csv = try store.statsCSV(config: config, now: now)
    #expect(csv.contains("day,2026-12-08,2026-12-08,inbox.zeroDays,all,,,1,count,"))
  }

  @Test func deletingAnInboxTaskShrinksTheInbox() throws {
    let store = try Store.inMemory()
    let service = TaskService(store: store, reminders: FakeReminders())
    let now = day(8)
    let items = try service.capture("A\nB", calendar: .current, now: now)
    try store.softDelete("task", id: items[0].id, at: now.addingTimeInterval(60))
    let report = try store.statsReport(.week, config: config, now: now.addingTimeInterval(120))
    #expect(report.value("inbox.size.end") == 1)
  }

  @Test func completedTasksShareBothStageMediansAcrossWindows() throws {
    let store = try Store.inMemory()
    try store.writer.write {
      try $0.execute(
        sql: "UPDATE statMeta SET value = ? WHERE key = 'newEventsSince'",
        arguments: [day(1)])
    }
    let area = Area(name: "Work", kind: .work, weeklyHours: 40)
    try store.save(AreaRecord(area, at: day(1)), at: day(1))
    let service = TaskService(store: store, reminders: FakeReminders())
    let tasks = try service.capture("A\nB\nC", calendar: .current, now: day(1))
    let a = tasks[0].id
    let b = tasks[1].id
    let c = tasks[2].id
    let answer = Clarification(title: "Action", outcome: .next, areaID: area.id)
    try service.clarify(a, answer, now: day(3))
    try service.setStatus(a, .waiting, now: day(4))
    try service.setStatus(a, .next, now: day(8))
    try service.clarify(c, answer, now: day(9))
    try service.complete(a, now: day(10))
    try service.clarify(b, Clarification(title: "B", outcome: .done, areaID: area.id), now: day(10))
    // A spent 2 days in the inbox, 1 + 2 as next; B spent 9 and 0. C is still open.
    let week = try store.statsReport(.week, config: config, now: day(10))
    #expect(week.value("time.toDone.median") == 9)
    #expect(week.value("time.doneInInbox.median") == 5.5)
    #expect(week.value("time.asNext.median") == 1.5)
    #expect(week.value("time.inInbox.median") == 8.5)
    let later = try store.statsReport(.week, config: config, now: day(17))
    #expect(later.previousValue("time.asNext.median") == 1.5)
    let csv = try store.statsCSV(config: config, now: day(17))
    #expect(csv.contains("week,2026-12-07,2026-12-13,time.asNext.median,all,,,1.5,days,false"))
    try service.setStatus(b, .next, now: day(18))
    let month = try store.statsReport(.month, config: config, now: day(18))
    #expect(month.value("time.doneInInbox.median") == 2)
    #expect(month.value("time.asNext.median") == 3)
  }
}
