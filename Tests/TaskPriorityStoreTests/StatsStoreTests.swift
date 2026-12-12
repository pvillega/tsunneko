import Foundation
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

  @Test func streaksStartWithHabitDataAndReflectReopensAndTimeOff() throws {
    let store = try seeded()
    let monday = date("2026-12-07T10:00:00Z")
    let tuesday = date("2026-12-08T10:00:00Z")
    let saturday = date("2026-12-12T10:00:00Z")
    func streaks() throws -> [Streak] {
      try store.streaks(
        config: config(), now: saturday, workDays: [2, 3, 4, 5, 6],
        holidays: [Holiday(day: tuesday, isHalf: true), Holiday(day: date("2026-12-09T10:00:00Z"))])
    }
    try store.record(
      HistoryRecord(taskId: task, projectId: nil, kind: .captured, at: date("2026-12-01T10:00:00Z"))
    )
    #expect(try streaks().allSatisfy { $0.marks.isEmpty })
    try store.logRitual(.dailyPlanning, trigger: monday, outcome: .done, at: monday)
    try store.logRitual(.shutdown, trigger: monday, outcome: .skipped, at: monday)
    try store.logRitual(.shutdown, trigger: tuesday, outcome: .done, at: tuesday)
    try store.logRitual(.weeklyReview, trigger: tuesday, outcome: .done, at: saturday)
    try store.record(HistoryRecord(taskId: task, projectId: nil, kind: .done, at: tuesday))
    let runs = try streaks()
    #expect(runs.map(\.kind) == [.dailyPlanning, .shutdown, .taskDone, .weeklyReview])
    #expect(runs[0].marks.map(\.mark) == [.kept, .safetyNet, .paused, .missed, .missed, .paused])
    #expect(runs[1].marks.prefix(2).map(\.mark) == [.safetyNet, .kept])
    #expect(runs[2].best == 1)
    #expect(runs[3].marks.map(\.mark) == [.kept])
    try store.record(HistoryRecord(taskId: task, projectId: nil, kind: .reopened, at: saturday))
    #expect(try streaks()[2].best == 0)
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
