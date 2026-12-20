import Foundation
import TaskPriorityCore
import TaskPriorityStore
import Testing

@testable import TaskPriorityIPC

extension StatsToolTests {
  @Test func weeklyPlanComparisonStopsAtTheSameWeekday() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = 2
    let store = try Store.inMemory()
    let friday = ISO8601DateFormatter().date(from: "2026-12-04T12:00:00Z")!
    let now = friday.addingTimeInterval(10 * 86400)
    var task = TaskRecord(inbox: "Private", at: friday)
    task.status = .next
    try store.save(task, at: friday)
    try store.logRitual(.weeklyReview, trigger: friday, outcome: .done, at: friday)
    try store.record(
      HistoryRecord(
        taskId: task.id, projectId: nil, kind: .done,
        at: friday.addingTimeInterval(4 * 86400), utcOffset: 0))
    let handler = IPCHandler(
      service: TaskService(store: store, reminders: FakeReminders()),
      engineContext: { _ in throw IPCError.badMessage("unused") }, calendar: calendar,
      clock: { now })
    guard case .stats(let stats) = handler.handle(.stats(StatsRequest(period: .week))) else {
      Issue.record("stats failed")
      return
    }
    let kept = try #require(stats.metrics.first { $0.id == "weeklyPlan.kept" })
    #expect(kept.value == nil && kept.previous == 0)
    #expect(stats.metrics.first { $0.id == "weeklyPlan.planned" }?.previous == 1)
    #expect(stats.metrics.first { $0.id == "weeklyPlan.unplanned" }?.previous == 0)
  }
}
