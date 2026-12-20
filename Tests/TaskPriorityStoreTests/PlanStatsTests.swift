import Foundation
import GRDB
import Testing

@testable import TaskPriorityStore

extension StatsStoreTests {
  @Test func dailyAndWeeklyPlansClassifyTheSameWorkIndependently() throws {
    let store = try seeded()
    let friday = date("2026-12-04T12:00:00Z")
    let monday = date("2026-12-07T12:00:00Z")
    let tuesday = date("2026-12-08T12:00:00Z")
    try store.writer.write {
      try $0.execute(
        sql: "UPDATE statMeta SET value = ? WHERE key = 'newEventsSince'", arguments: [friday])
    }
    try store.logRitual(.weeklyReview, trigger: friday, outcome: .done, at: friday)
    var extra = TaskRecord(inbox: "Added later", at: monday)
    extra.status = .next
    try store.save(extra, at: monday)
    try store.recordPlan([extra.id], at: monday, config: config())
    for id in [task, extra.id] {
      try store.record(
        HistoryRecord(taskId: id, projectId: nil, kind: .done, at: monday, utcOffset: 0))
    }
    let week = try store.statsReport(.week, config: config(), now: monday)
    #expect(week.value("weeklyPlan.planned") == 1)
    #expect(week.value("weeklyPlan.kept") == 1)
    #expect(week.value("weeklyPlan.unplanned") == 1)
    #expect(week.value("plan.kept") == 1)
    #expect(week.value("plan.unplanned") == 1)
    #expect(week.previousValue("weeklyPlan.planned") == nil)
    let csv = try store.statsCSV(config: config(), now: monday)
    #expect(csv.contains("week,2026-12-07,2026-12-13,weeklyPlan.kept,all,,,1,count,true"))
    #expect(csv.contains("week,2026-12-07,2026-12-13,plan.unplanned,all,,,1,count,true"))
    try store.record(HistoryRecord(taskId: task, projectId: nil, kind: .reopened, at: tuesday))
    let updated = try store.statsReport(.week, config: config(), now: tuesday)
    #expect(updated.value("weeklyPlan.kept") == 0)
    #expect(updated.value("plan.unplanned") == 0)
    #expect(updated.value("weeklyPlan.unplanned") == 1)
  }

  @Test func latestCompletedReviewCanReplaceAPlanWithAnEmptyOne() throws {
    let store = try seeded()
    let friday = date("2026-12-04T12:00:00Z")
    let saturday = date("2026-12-05T12:00:00Z")
    let monday = date("2026-12-07T12:00:00Z")
    try store.logRitual(.weeklyReview, trigger: friday, outcome: .done, at: friday)
    var record = try #require(store.tasks().first)
    record.orphanedAt = saturday
    try store.save(record, at: saturday)
    try store.logRitual(.weeklyReview, trigger: friday, outcome: .done, at: saturday)
    try store.logRitual(.weeklyReview, trigger: monday, outcome: .skipped, at: monday)
    try store.record(
      HistoryRecord(taskId: task, projectId: nil, kind: .done, at: monday, utcOffset: 0))
    let week = try store.statsReport(.week, config: config(), now: monday)
    #expect(week.value("weeklyPlan.planned") == 0)
    #expect(week.value("weeklyPlan.unplanned") == 1)
    #expect(week.value("plan.unplanned") == nil)
    let next = try store.statsReport(.week, config: config(), now: date("2026-12-14T12:00:00Z"))
    #expect(next.value("weeklyPlan.planned") == nil)
    #expect(next.previousValue("weeklyPlan.unplanned") == 1)
  }
}
