import Foundation
import GRDB
import TaskPriorityCore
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
    // Only the weekly review fixes the week's plan; daily planning doesn't replace it.
    try store.logRitual(.dailyPlanning, trigger: monday, outcome: .done, at: monday)
    #expect(try store.history(since: friday).filter { $0.kind == .weeklyPlan }.count == 1)
    try store.recordPlan([extra.id], at: monday, config: config())
    // Planning again the same day doesn't plan it twice.
    try store.recordPlan([extra.id], at: monday.addingTimeInterval(60), config: config())
    #expect(try store.history(since: monday).filter { $0.kind == .planned }.count == 1)
    for id in [task, extra.id] {
      try store.record(
        HistoryRecord(taskId: id, projectId: nil, kind: .done, at: monday, utcOffset: 0))
    }
    let week = try store.statsReport(.week, config: config(), now: monday)
    #expect(week.value("weeklyPlan.planned") == 1)
    #expect(week.value("weeklyPlan.kept") == 1)
    #expect(week.value("weeklyPlan.unplanned") == 1)
    #expect(week.value("plan.planned") == 1)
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

  @Test func aRangeFindsEachWeeksPlanUpToItsLastDay() throws {
    let store = try seeded()
    // One plan per week: the review before 30 November, then the one before 7 December.
    for at in ["2026-11-27T12:00:00Z", "2026-12-04T12:00:00Z"] {
      try store.logRitual(.weeklyReview, trigger: date(at), outcome: .done, at: date(at))
    }
    func planned(_ from: String, _ to: String) throws -> Double? {
      try store.statValues(range: LocalDay(iso: from)!...LocalDay(iso: to)!, config: config())
        .first { $0.metric == "weeklyPlan.planned" && $0.group == .all }?.value
    }
    #expect(try planned("2026-12-07", "2026-12-13") == 1)
    #expect(try planned("2026-12-06", "2026-12-06") == 1)
    #expect(try planned("2026-12-14", "2026-12-20") == nil)
  }

  @Test func replanningAddsTasksThatFollowOneAlreadyPlanned() throws {
    let store = try seeded()
    let monday = date("2026-12-07T09:00:00Z")
    var later = TaskRecord(inbox: "Added later", at: monday)
    later.status = .next
    try store.save(later, at: monday)
    try store.recordPlan([task], at: monday, config: config())
    try store.recordPlan([task, later.id], at: monday.addingTimeInterval(60), config: config())
    let planned = try store.history(since: monday).filter { $0.kind == .planned }
    #expect(planned.map(\.taskId) == [task, later.id])
  }
}
