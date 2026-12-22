import Foundation
import GRDB
import TaskPriorityCore
import Testing

@testable import TaskPriorityStore

/// Fixes to phase one's counts, checked on fresh stores and on databases that already ran v6.
@Suite struct StatsFixTests {
  let utc = TimeZone(identifier: "UTC")!
  let config = StatsConfig(
    calendar: StatsCalendar(firstWeekday: 2, yearStart: .newYear),
    timeZone: TimeZone(identifier: "UTC")!)
  let work = Area(name: "Work", kind: .work, weeklyHours: 40)
  let alpha: Project

  init() { alpha = Project(name: "Alpha", areaID: work.id, share: 0.5) }

  func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

  var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    return calendar
  }

  func seeded(deadline: Date? = nil) throws -> (Store, TaskService, UUID) {
    let store = try Store.inMemory()
    let start = date("2026-12-01T09:00:00Z")
    try store.save(AreaRecord(work, at: start), at: start)
    try store.save(ProjectRecord(alpha, at: start), at: start)
    var record = TaskRecord(inbox: "Write report", at: start)
    record.areaId = work.id
    record.projectId = alpha.id
    record.status = .next
    record.estimateMin = 15
    record.estimateLikely = 30
    record.estimateMax = 60
    record.deadline = deadline
    try store.save(record, at: start)
    return (store, TaskService(store: store, reminders: FakeReminders()), record.id)
  }

  func rows(_ store: Store, _ kind: HistoryRecord.Kind) throws -> Int {
    try store.history(since: .distantPast).filter { $0.kind == kind }.count
  }

  func weekValue(_ store: Store, _ day: String, _ metric: String, now: Date) throws -> Double? {
    try store.refreshStats(config, now: now)
    let period = config.calendar.period(.week, containing: LocalDay(iso: day)!)
    return try store.statValues(period).first { $0.metric == metric && $0.group == .all }?.value
  }

  @Test func doneAndDropTwiceCountOnceAndReopenThenDoneCountsOnce() throws {
    let (store, service, id) = try seeded()
    try service.complete(id, now: date("2026-12-08T10:00:00Z"))
    try service.complete(id, now: date("2026-12-08T10:00:01Z"))
    #expect(try rows(store, .done) == 1)

    try service.setStatus(id, .next, now: date("2026-12-08T11:00:00Z"))
    try service.complete(id, now: date("2026-12-08T12:00:00Z"))
    #expect(
      try weekValue(store, "2026-12-08", "tasks.done", now: date("2026-12-08T13:00:00Z")) == 1)

    let (dropStore, dropService, other) = try seeded()
    try dropService.setStatus(other, .dropped, now: date("2026-12-08T10:00:00Z"))
    try dropService.setStatus(other, .dropped, now: date("2026-12-08T10:00:01Z"))
    #expect(try rows(dropStore, .dropped) == 1)
  }

  @Test func boardAndGoalCountsSkipAReopenedDone() throws {
    let (store, service, id) = try seeded()
    try service.complete(id, now: date("2026-12-08T10:00:00Z"))
    #expect(try store.minutesWorked(since: date("2026-12-07T00:00:00Z"))[alpha.id] == 30)
    try service.setStatus(id, .next, now: date("2026-12-08T11:00:00Z"))
    #expect(try store.minutesWorked(since: date("2026-12-07T00:00:00Z"))[alpha.id] ?? 0 == 0)
    #expect(try store.lastWorked()[alpha.id] == nil)
  }

  @Test func aDeadlinePassedBetweenSyncsIsMissedOnceWhicheverComesFirst() throws {
    let deadline = date("2026-12-08T10:00:00Z")
    // Completed late before any sync saw the deadline pass.
    let (store, service, id) = try seeded(deadline: deadline)
    try service.complete(id, now: date("2026-12-08T12:00:00Z"))
    try tick(store, now: date("2026-12-08T13:00:00Z"))
    #expect(try rows(store, .deadlineMissed) == 1)
    #expect(
      try store.history(since: .distantPast).first { $0.kind == .deadlineMissed }?.at == deadline)

    // A sync saw it first, then the late Done.
    let (seen, seenService, seenID) = try seeded(deadline: deadline)
    try tick(seen, now: date("2026-12-08T11:00:00Z"))
    try seenService.complete(seenID, now: date("2026-12-08T12:00:00Z"))
    #expect(try rows(seen, .deadlineMissed) == 1)

    // Done in time: no miss.
    let (early, earlyService, earlyID) = try seeded(deadline: deadline)
    try earlyService.complete(earlyID, now: date("2026-12-08T09:00:00Z"))
    try tick(early, now: date("2026-12-08T13:00:00Z"))
    #expect(try rows(early, .deadlineMissed) == 0)

    // Done at the deadline itself: still in time.
    let (onTime, onTimeService, onTimeID) = try seeded(deadline: deadline)
    try onTimeService.complete(onTimeID, now: deadline)
    #expect(try rows(onTime, .deadlineMissed) == 0)

    // A sync at the deadline itself: not missed yet.
    let (atDeadline, _, _) = try seeded(deadline: deadline)
    try tick(atDeadline, now: deadline)
    #expect(try rows(atDeadline, .deadlineMissed) == 0)
  }

  func tick(_ store: Store, now: Date, rituals: [Ritual] = []) throws {
    let context = try store.engineContext(
      now: now, calendar: calendar,
      workHours: [.weekly(weekdays: Set(1...7), startMinute: 0, endMinute: 24 * 60)], events: [])
    try store.recordStatsTick(context: context, rituals: rituals, inboxCount: 0, config: config)
  }

  func expiries(_ store: Store) throws -> Int {
    try store.writer.read {
      try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM ritualLog WHERE outcome = 'expired'") ?? 0
    }
  }

  /// A store whose new-event metrics (expiries) start on 1 November.
  func ritualStore() throws -> Store {
    let store = try Store.inMemory()
    try store.writer.write {
      try $0.execute(
        sql: "INSERT OR REPLACE INTO statMeta (key, value) VALUES ('newEventsSince', ?)",
        arguments: [date("2026-11-01T00:00:00Z")])
    }
    return store
  }

  @Test func movingARitualDoesNotReplayExpiriesAndALongGapCatchesUp() throws {
    let store = try ritualStore()
    let nine = Ritual(kind: .dailyPlanning, weekdays: Set(1...7), minute: 9 * 60, expiryHours: 4)
    // 1 November to 9 December: 39 expiries, more than the old cap of 32.
    try tick(store, now: date("2026-12-10T12:00:00Z"), rituals: [nine])
    #expect(try expiries(store) == 39)

    // Moved to 10:00: settled days get no second expiry.
    let ten = Ritual(kind: .dailyPlanning, weekdays: Set(1...7), minute: 10 * 60, expiryHours: 4)
    try tick(store, now: date("2026-12-10T12:05:00Z"), rituals: [ten])
    #expect(try expiries(store) == 39)
    // 10 and 11 December expire at the new time.
    try tick(store, now: date("2026-12-11T15:00:00Z"), rituals: [ten])
    #expect(try expiries(store) == 41)
  }

  @Test func expiriesCountFromTheFirstTrackedTriggerAndNeverReachBackPastTheLastTick() throws {
    let daily = Ritual(kind: .dailyPlanning, weekdays: Set(1...7), minute: 9 * 60, expiryHours: 4)
    // Tracking started at a trigger; the tick lands exactly as the next one expires.
    let store = try ritualStore()
    try store.writer.write {
      try $0.execute(
        sql: "UPDATE statMeta SET value = ? WHERE key = 'newEventsSince'",
        arguments: [date("2026-12-07T09:00:00Z")])
    }
    try tick(store, now: date("2026-12-08T13:00:00Z"), rituals: [daily])
    #expect(try expiries(store) == 2)

    // Monday only, then every day: Tuesday expired before the change was seen, so it stays settled.
    let widened = try ritualStore()
    try widened.writer.write {
      try $0.execute(
        sql: "UPDATE statMeta SET value = ? WHERE key = 'newEventsSince'",
        arguments: [date("2026-12-07T00:00:00Z")])
    }
    let monday = Ritual(kind: .dailyPlanning, weekdays: [2], minute: 9 * 60, expiryHours: 4)
    try tick(widened, now: date("2026-12-08T13:00:00Z"), rituals: [monday])
    #expect(try expiries(widened) == 1)
    try tick(widened, now: date("2026-12-08T14:00:00Z"), rituals: [daily])
    #expect(try expiries(widened) == 1)
  }

  @Test func aDuplicateExpiryLoggedBeforeTheFixDoesNotCount() throws {
    let store = try ritualStore()
    try store.logRitual(
      .dailyPlanning, trigger: date("2026-12-08T09:00:00Z"), outcome: .done,
      at: date("2026-12-08T09:05:00Z"))
    // What the old tick wrote after the ritual moved to 10:00.
    try store.logRitual(
      .dailyPlanning, trigger: date("2026-12-08T10:00:00Z"), outcome: .expired,
      at: date("2026-12-08T14:00:00Z"))
    // Two expiries for one day: only one counts.
    try store.logRitual(
      .shutdown, trigger: date("2026-12-08T17:00:00Z"), outcome: .expired,
      at: date("2026-12-08T21:00:00Z"))
    try store.logRitual(
      .shutdown, trigger: date("2026-12-08T18:00:00Z"), outcome: .expired,
      at: date("2026-12-08T22:00:00Z"))
    let now = date("2026-12-09T12:00:00Z")
    #expect(try weekValue(store, "2026-12-08", "rituals.dailyPlanning.done", now: now) == 1)
    #expect(try weekValue(store, "2026-12-08", "rituals.dailyPlanning.expired", now: now) == 0)
    #expect(try weekValue(store, "2026-12-08", "rituals.shutdown.expired", now: now) == 1)
  }

  @Test func aDatabaseThatRanV6GetsTheV7BackfillOnceAndRebuildsItsCache() throws {
    let queue = try DatabaseQueue()
    try Schema.migrator.migrate(queue, upTo: "v6: stats")
    let (live, merged) = (UUID(), UUID())
    let created = date("2026-12-07T08:00:00Z")
    try queue.write { db in
      for (id, deleted) in [(live, false), (merged, true)] {
        try db.execute(
          sql: """
            INSERT INTO task (id, title, status, timedKind, createdAt, updatedAt, deletedAt)
            VALUES (?, 'T', 'inbox', 'cue', ?, ?, ?)
            """,
          arguments: [id, created, created, deleted ? date("2026-12-08T10:00:00Z") : nil])
      }
      // What v6 backfilled, and a cache built by the shipped version.
      try db.execute(
        sql: """
          INSERT INTO history (id, taskId, kind, at, minutes, detail)
          VALUES (?, ?, 'captured', ?, 0, 'backfilled')
          """, arguments: [UUID(), live, created])
      try db.execute(
        sql: "INSERT OR REPLACE INTO statMeta (key, value) VALUES ('fingerprint', 'v1 old')")
    }
    let store = try Store(writer: queue)
    #expect(try rows(store, .captured) == 2)
    #expect(
      try weekValue(store, "2026-12-07", "tasks.captured", now: date("2026-12-09T12:00:00Z")) == 2)
    // Opening it again adds nothing.
    _ = try Store(writer: queue)
    #expect(try rows(store, .captured) == 2)
  }

  @Test func aMarkSetLaterOnAnEarlierOccurrenceCountsFromThatOccurrence() throws {
    let store = try Store.inMemory()
    try store.setMark(
      .done,
      for: OccurrenceKey(externalIdentifier: "S1", occurrenceDate: date("2026-12-06T12:00:00Z")),
      at: date("2026-12-12T12:00:00Z"))
    let now = date("2026-12-12T13:00:00Z")
    // Sunday 6 December is in the week before (weeks start on Monday).
    #expect(try weekValue(store, "2026-12-06", "calendar.marked.done", now: now) == 1)
    #expect(try weekValue(store, "2026-12-07", "calendar.marked.done", now: now) == 0)
  }

  @Test func movingToAnEarlierTimeZoneDropsDaysThatHaveNotComeYet() throws {
    let store = try Store.inMemory()
    try store.writer.write {
      try $0.execute(
        sql: "INSERT OR REPLACE INTO statMeta (key, value) VALUES ('newEventsSince', ?)",
        arguments: [date("2026-12-10T12:00:00Z")])
    }
    // Recorded in UTC+1, so their days do not depend on the reader's time zone.
    try store.record(
      HistoryRecord(
        taskId: nil, projectId: nil, kind: .captured, at: date("2026-12-12T11:00:00Z"),
        utcOffset: 3600))
    try store.record(
      HistoryRecord(
        taskId: nil, projectId: nil, kind: .done, at: date("2026-12-12T23:30:00Z"),
        utcOffset: 3600))
    func config(_ hours: Int) -> StatsConfig {
      StatsConfig(
        calendar: StatsCalendar(firstWeekday: 2, yearStart: .newYear),
        timeZone: TimeZone(secondsFromGMT: hours * 3600)!)
    }
    let week = config(1).calendar.period(.week, containing: LocalDay(iso: "2026-12-12")!)
    func done() throws -> Double? {
      try store.statValues(week).first { $0.metric == "tasks.done" && $0.group == .all }?.value
    }
    // 00:30 on 13 December in UTC+1: the Done counts.
    try store.refreshStats(config(1), now: date("2026-12-12T23:30:00Z"))
    #expect(try done() == 1)
    // An hour later in UTC-5 it is 19:30 on 12 December, and that Done's day has not come.
    let csv = try store.statsCSV(config: config(-5), now: date("2026-12-13T00:30:00Z"))
    #expect(try done() == 0)
    #expect(!csv.contains("day,2026-12-13"))
  }
}
