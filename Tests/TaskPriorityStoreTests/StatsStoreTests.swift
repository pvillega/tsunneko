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

@Suite struct StatsStoreRegressionTests {
  let utc = TimeZone(identifier: "UTC")!
  let config = StatsConfig(
    calendar: StatsCalendar(firstWeekday: 2, yearStart: .newYear),
    timeZone: TimeZone(identifier: "UTC")!)

  func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

  func value(_ store: Store, _ kind: StatPeriodKind, _ day: String, _ metric: String) throws
    -> Double?
  {
    let period = config.calendar.period(kind, containing: LocalDay(iso: day)!)
    return try store.statValues(period).first { $0.metric == metric && $0.group == .all }?.value
  }

  @Test func legacyReopensAndMergePairsCountOnceAfterUpgrading() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v5: goals")
    let kept = UUID()
    let merged = UUID()
    try queue.write { db in
      for (id, deleted) in [(kept, false), (merged, true)] {
        try db.execute(
          sql: """
            INSERT INTO task (id, title, status, timedKind, createdAt, updatedAt, deletedAt)
            VALUES (?, 'T', 'inbox', 'cue', ?, ?, ?)
            """,
          arguments: [
            id, date("2026-12-07T08:00:00Z"), date("2026-12-07T08:00:00Z"),
            deleted ? date("2026-12-08T10:00:00Z") : nil,
          ])
      }
      let rows: [(UUID, String, String, String)] = [
        (kept, "done", "2026-12-07T10:00:00Z", ""),
        // Before v6 a reopen was a status change.
        (kept, "statusChanged", "2026-12-07T11:00:00Z", "done → inbox"),
        // Before v6 a merge logged the drop twice.
        (merged, "dropped", "2026-12-08T10:00:00Z", "inbox → dropped"),
        (merged, "dropped", "2026-12-08T10:00:00Z", "merged into \(kept)"),
      ]
      for (task, kind, at, detail) in rows {
        try db.execute(
          sql:
            "INSERT INTO history (id, taskId, kind, at, minutes, detail) VALUES (?, ?, ?, ?, 0, ?)",
          arguments: [UUID(), task, kind, date(at), detail])
      }
    }
    let store = try Store(writer: queue)
    try store.refreshStats(config, now: date("2026-12-09T12:00:00Z"))
    #expect(try value(store, .week, "2026-12-07", "tasks.done") == 0)
    #expect(try value(store, .week, "2026-12-07", "tasks.dropped") == 0)
    #expect(try value(store, .week, "2026-12-07", "tasks.merged") == 1)
    // The soft-deleted duplicate was captured too.
    #expect(try value(store, .week, "2026-12-07", "tasks.captured") == 2)
    // The source rows are kept as they were.
    #expect(try store.history(since: .distantPast).filter { $0.kind == .dropped }.count == 2)
  }

  @Test func ritualsCountWithoutAnyTaskHistory() throws {
    let store = try Store.inMemory()
    try store.logRitual(
      .dailyPlanning, trigger: date("2026-12-08T09:00:00Z"), outcome: .done,
      at: date("2026-12-08T09:05:00Z"))
    try store.refreshStats(config, now: date("2026-12-09T12:00:00Z"))
    #expect(try value(store, .week, "2026-12-08", "rituals.dailyPlanning.done") == 1)
  }

  @Test func futureDaysStayOutUntilTheyArrive() throws {
    let store = try Store.inMemory()
    try store.logRitual(
      .shutdown, trigger: date("2026-12-12T17:30:00Z"), outcome: .done,
      at: date("2026-12-12T17:35:00Z"))
    try store.refreshStats(config, now: date("2026-12-12T18:00:00Z"))
    try store.setHoliday(
      Holiday(day: date("2026-12-25T00:00:00Z")), calendar: utcCalendar,
      at: date("2026-12-12T18:00:00Z"))
    try store.refreshStats(config, now: date("2026-12-12T18:01:00Z"))
    #expect(try value(store, .year, "2026-12-12", "calendar.daysOff") == 0)
    let csv = try store.statsCSV(config: config, now: date("2026-12-12T18:02:00Z"))
    #expect(!csv.contains("day,2026-12-25") && !csv.contains("day,2026-12-26"))
    // Once the day comes, it counts.
    try store.refreshStats(config, now: date("2026-12-25T12:00:00Z"))
    #expect(try value(store, .year, "2026-12-25", "calendar.daysOff") == 1)
  }

  @Test func aLateBackdatedEventBuildsTheSameCacheAsAFreshRebuild() throws {
    let store = try Store.inMemory()
    let now = date("2026-12-12T12:00:00Z")
    try store.record(
      HistoryRecord(taskId: nil, projectId: nil, kind: .captured, at: date("2026-12-12T09:00:00Z")))
    try store.refreshStats(config, now: now)
    try store.record(
      HistoryRecord(taskId: nil, projectId: nil, kind: .done, at: date("2026-12-01T09:00:00Z")))
    let incremental = try store.statsCSV(config: config, now: now)
    #expect(incremental.contains("day,2026-12-06,2026-12-06,tasks.done,all,,,0,count,false"))
    try store.writer.write { try $0.execute(sql: "DELETE FROM statMeta WHERE key = 'fingerprint'") }
    #expect(try store.statsCSV(config: config, now: now) == incremental)
  }

  @Test func csvQuotesEveryLineBreak() {
    #expect(Store.csvField("A\r\nB") == "\"A\r\nB\"")
    #expect(Store.csvField("Plain") == "Plain")
  }

  var utcCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    return calendar
  }
}

@Suite struct StatsReportRuleTests {
  func report(_ now: [String: Double?], _ before: [String: Double?]) -> StatsReport {
    let day = LocalDay(iso: "2026-12-07")!
    return StatsReport(
      period: StatPeriod(kind: .week, start: day, end: day.adding(days: 6)),
      current: day...day, previous: day...day, finished: false, values: now,
      previousValues: before, dataStart: day)
  }

  @Test func aMissShowsInAFirstWeekWithNothingToCompare() {
    let first = report(["deadlines.missed": 1, "tasks.done": 3], [:])
    #expect(first.highlights == [.done, .deadlinesMissed])
    // Missed the week before as well: not new, no card.
    let again = report(["deadlines.missed": 1], ["deadlines.missed": 2])
    #expect(again.highlights.isEmpty)
  }

  @Test func delayedNeedsEveryPart() {
    let r = report(
      ["tasks.snoozed": 4, "appointments.missed": 1, "deadlines.missed": 0],
      ["tasks.snoozed": 3, "appointments.missed": nil, "deadlines.missed": nil])
    #expect(r.delayed == 5)
    // Only snoozes were tracked then: no data, not 3.
    #expect(r.previousDelayed == nil)
  }
}
