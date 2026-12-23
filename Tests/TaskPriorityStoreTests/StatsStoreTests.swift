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
    // These tests answer estimates in December 2026, after feedback tracking starts.
    try store.writer.write {
      try $0.execute(
        sql: "UPDATE statMeta SET value = ? WHERE key = 'estimatesSince'",
        arguments: [date("2026-11-01T00:00:00Z")])
    }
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

  @Test func onlyTheTimeOffSampleMarksADayOff() throws {
    let store = try seeded()
    let now = date("2026-12-08T10:00:00Z")
    try store.record(
      HistoryRecord(taskId: task, projectId: nil, kind: .captured, at: date("2026-12-01T10:00:00Z"))
    )
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    // One item in the inbox is a sample of 1, not a day off.
    try store.recordStatsTick(
      context: EngineContext(now: now, calendar: calendar), rituals: [], inboxCount: 1,
      config: config())
    let report = try store.statsReport(.week, config: config(), now: now)
    #expect(report.value("calendar.daysOff") == 0)
  }

  @Test(arguments: [
    ("Off all of today", "2026-12-08", "2026-12-09", true, nil, 1.0),
    ("Off today but skipped", "2026-12-08", "2026-12-09", true, OccurrenceMark.skipped, 0),
    ("Off from tomorrow", "2026-12-09", "2026-12-10", true, nil, 0),
    ("Off until this morning", "2026-12-07", "2026-12-08", true, nil, 0),
    ("Off starting now", "2026-12-08T10:00:00Z", "2026-12-09", true, nil, 1),
    ("Off ending now", "2026-12-07", "2026-12-08T10:00:00Z", true, nil, 0),
    ("A busy meeting now", "2026-12-08T09:00:00Z", "2026-12-08T11:00:00Z", false, nil, 0),
  ])
  func theTimeOffSampleNeedsAnUnskippedDayOffCoveringNow(
    title: String, start: String, end: String, allDay: Bool, mark: OccurrenceMark?,
    daysOff: Double
  ) throws {
    let store = try seeded()
    let now = date("2026-12-08T10:00:00Z")
    func at(_ text: String) -> Date { date(text.count == 10 ? text + "T00:00:00Z" : text) }
    try store.record(
      HistoryRecord(taskId: task, projectId: nil, kind: .captured, at: date("2026-12-01T10:00:00Z"))
    )
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    let key = OccurrenceKey(externalIdentifier: title, occurrenceDate: at(start))
    let event = CalendarEvent(
      key: key, title: title, calendarID: "work", start: at(start), end: at(end), isAllDay: allDay)
    try store.recordStatsTick(
      context: EngineContext(
        now: now, calendar: calendar, events: [event], marks: mark.map { [key: $0] } ?? [:]),
      rituals: [], inboxCount: 0, config: config())
    let report = try store.statsReport(.week, config: config(), now: now)
    #expect(report.value("calendar.daysOff") == daysOff)
  }

  @Test func aProjectIsLoggedOnceWhenItStartsStarvingAndOnceWhenItRecovers() throws {
    let store = try seeded()
    let alpha = Project(name: "Alpha", areaID: work.id, share: 0.5)
    try store.save(
      ProjectRecord(alpha, at: date("2026-12-01T09:00:00Z")), at: date("2026-12-01T09:00:00Z"))
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    let spec = TaskItem(
      title: "Spec", areaID: work.id, projectID: alpha.id, createdAt: date("2026-12-01T09:00:00Z"))
    func tick(_ now: String, lastWorked: String) throws {
      try store.recordStatsTick(
        context: EngineContext(
          now: date(now), calendar: calendar,
          workHours: [.weekly(weekdays: [2, 3, 4, 5, 6], startMinute: 9 * 60, endMinute: 17 * 60)],
          areas: [work], projects: [alpha], tasks: [spec],
          lastWorked: [alpha.id: date(lastWorked)], minutesWorkedThisWeek: [alpha.id: 10_000]),
        rituals: [], inboxCount: 0, config: config())
    }
    func logged() throws -> [HistoryRecord.Kind] {
      try store.history(since: .distantPast).map(\.kind).filter {
        $0 == .projectStarving || $0 == .projectRecovered
      }
    }
    // Unseen for five working days, on two syncs in a row.
    try tick("2026-12-08T10:00:00Z", lastWorked: "2026-12-01T10:00:00Z")
    try tick("2026-12-08T11:00:00Z", lastWorked: "2026-12-01T10:00:00Z")
    #expect(try logged() == [.projectStarving])
    try tick("2026-12-08T12:00:00Z", lastWorked: "2026-12-08T11:30:00Z")
    try tick("2026-12-08T13:00:00Z", lastWorked: "2026-12-08T11:30:00Z")
    #expect(try logged() == [.projectStarving, .projectRecovered])
  }

  @Test func aTaskWithNoDeadlineDoesNotHideALaterMissedOne() throws {
    let store = try seeded()
    let now = date("2026-12-08T10:00:00Z")
    var late = TaskRecord(inbox: "Send invoice", at: date("2026-12-01T09:00:00Z"))
    late.areaId = work.id
    late.status = .next
    late.deadline = date("2026-12-07T17:00:00Z")
    try store.save(late, at: date("2026-12-01T09:00:00Z"))
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    let open = TaskItem(title: "Write report", areaID: work.id, createdAt: now)
    try store.recordStatsTick(
      context: EngineContext(now: now, calendar: calendar, tasks: [open, try #require(late.item)]),
      rituals: [],
      inboxCount: 0, config: config())
    let missed = try store.history(since: .distantPast).filter { $0.kind == .deadlineMissed }
    #expect(missed.map(\.taskId) == [late.id])
  }

  @Test func theWeeklyReviewStreakShowsInTheMonthAfterOneWithNoFinishedWeek() throws {
    let store = try seeded()
    // Data starts on Monday 30 Nov, and that week ends in December, so November has no standing.
    try store.record(
      HistoryRecord(taskId: task, projectId: nil, kind: .done, at: date("2026-11-30T10:00:00Z")))
    let now = date("2026-12-09T10:00:00Z")
    let streaks = try store.streaks(
      config: config(), now: now, workDays: [2, 3, 4, 5, 6], holidays: [])
    let csv = try store.statsCSV(config: config(), now: now, streaks: streaks)
    let review = csv.split(whereSeparator: \.isNewline).filter {
      $0.contains(",streak.weeklyReview.current,")
    }
    #expect(!review.contains { $0.hasPrefix("month,2026-11-01,") })
    #expect(review.contains { $0.hasPrefix("month,2026-12-01,") })
  }

  @Test func aDayWhoseInboxNeverEmptiedIsNotAnInboxZeroDay() throws {
    let store = try seeded()
    let now = date("2026-12-08T10:00:00Z")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    let off = CalendarEvent(
      key: OccurrenceKey(externalIdentifier: "Off", occurrenceDate: date("2026-12-08T00:00:00Z")),
      title: "Off", calendarID: "work", start: date("2026-12-08T00:00:00Z"),
      end: date("2026-12-09T00:00:00Z"), isAllDay: true)
    // The inbox grows from 3 to 5 while the time-off sample goes from 0 to 1.
    for (minute, count, events) in [(0, 3, []), (1, 5, [off])] {
      try store.recordStatsTick(
        context: EngineContext(
          now: now.addingTimeInterval(Double(minute) * 60), calendar: calendar, events: events),
        rituals: [], inboxCount: count, config: config())
    }
    let report = try store.statsReport(.week, config: config(), now: now.addingTimeInterval(120))
    #expect(report.value("inbox.size.end") == 5)
    #expect(report.value("inbox.zeroDays") == 0)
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

  @Test func streaksPauseOnStoredFullDaysOffAndCountDataThatStartsToday() throws {
    let store = try seeded()
    let monday = date("2026-12-07T10:00:00Z")
    let wednesday = date("2026-12-09T10:00:00Z")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    func taskDone(_ now: Date) throws -> Streak {
      try store.streaks(config: config(), now: now, workDays: [2, 3, 4, 5, 6], holidays: [])[2]
    }
    try store.record(HistoryRecord(taskId: task, projectId: nil, kind: .done, at: monday))
    #expect(try taskDone(monday).marks.map(\.mark) == [.kept])
    try store.setHoliday(
      Holiday(day: date("2026-12-08T00:00:00Z")), calendar: calendar, at: monday)
    try store.setHoliday(Holiday(day: wednesday, isHalf: true), calendar: calendar, at: monday)
    let marks = try taskDone(wednesday).marks.map(\.mark)
    #expect(marks.prefix(2) == [.kept, .paused])
    #expect(marks[2] != .paused)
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

  @Test func aReminderCompletionAfterV8WithoutAnEstimateIsMissingNotUnknown() throws {
    let store = try seeded()
    // After the migration, the snapshot says whether the task had an estimate.
    let later = Date().addingTimeInterval(3600)
    try store.record(
      HistoryRecord(
        taskId: task, projectId: nil, kind: .done, at: later, minutes: 0,
        detail: "completed in Reminders"))
    let report = try store.statsReport(.day, config: config(), now: later)
    #expect(report.value("estimates.unknown") == 0)
    #expect(report.value("estimates.missing") == 1)
    #expect(report.value("estimates.coverage") == 0)
  }

  @Test func aBackdatedReminderCompletionLoggedAfterV8KeepsItsSnapshot() throws {
    // Real clock: the v8 migration stamps estimatesSince with it.
    let store = try Store.inMemory()
    let now = Date()
    let yesterday = now.addingTimeInterval(-86400)
    let area = Area(name: "Work", kind: .work, weeklyHours: 40)
    try store.save(AreaRecord(area, at: now), at: now)
    func task(_ reminder: String, estimate: Bool) throws {
      var record = TaskRecord(
        inbox: reminder, reminderID: reminder, at: now.addingTimeInterval(-2 * 86400))
      record.areaId = area.id
      record.status = .next
      record.listID = "L1"
      if estimate {
        record.estimateMin = 0
        record.estimateLikely = 0
        record.estimateMax = 5
      }
      try store.save(record, at: record.createdAt)
    }
    try task("R1", estimate: true)
    try task("R2", estimate: false)
    let result = try store.reconcile(
      reminders: ["R1", "R2"].map {
        ReminderEntry(
          id: $0, listID: "L1", title: $0, isCompleted: true, completionDate: yesterday)
      }, roles: [:], projectAreas: [:], now: now)
    try store.apply(result, at: now)
    let report = try store.statsReport(.day, offset: -1, config: config(), now: now)
    // Dated before v8 but logged after it: the snapshot says which had an estimate.
    #expect(report.value("estimates.unknown") == 0)
    #expect(report.value("estimates.missing") == 1)
    #expect(report.value("estimates.coverage") == 50)
    // Answers are tracked from the migration on, so the day before it has no data for them.
    let before = try store.statsReport(.day, offset: -2, config: config(), now: now)
    #expect(before.value("estimates.upTo15.answered") == nil)
    #expect(report.value("estimates.upTo15.answered") == nil)
    #expect(
      try store.statsReport(.day, config: config(), now: now)
        .value("estimates.upTo15.answered") == 0)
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

  @Test func manualRebuildRestoresMissingPeriodsWithoutNewEvents() throws {
    let store = try seeded()
    let config = config()
    let now = date("2026-12-09T10:00:00Z")
    let day = LocalDay(iso: "2026-12-03")!
    try store.record(
      HistoryRecord(
        taskId: task, projectId: nil, kind: .done, at: date("2026-12-03T18:00:00Z"), utcOffset: 0))
    try store.writer.write { db in
      try Store.sample(db, day: day, metric: StatMetric.commitmentsSample, 2, at: now)
      try Store.sample(db, day: day, metric: StatMetric.commitmentMinutesSample, 45, at: now)
    }
    func sources() throws -> [Row] {
      try store.writer.read { db in
        try Row.fetchAll(db, sql: "SELECT * FROM history ORDER BY id")
          + Row.fetchAll(db, sql: "SELECT * FROM statSample ORDER BY day, metric")
      }
    }
    let original = try sources()
    try store.refreshStats(config, now: now)
    try store.writer.write { try $0.execute(sql: "DELETE FROM statBucket") }
    try store.refreshStats(config, now: now)
    #expect(try store.statValues(config.calendar.period(.day, containing: day)).isEmpty)

    try store.refreshStats(config, now: now, forceRebuild: true)
    #expect(try sources() == original)
    for kind in StatPeriodKind.allCases {
      #expect(try done(store, config.calendar.period(kind, containing: day)) == 1)
    }
  }

  @Test func failedManualRebuildKeepsCachedTotalsAndPendingChanges() throws {
    let store = try seeded()
    let config = config()
    let now = date("2026-12-09T10:00:00Z")
    let day = config.calendar.period(.day, containing: LocalDay(iso: "2026-12-03")!)
    try store.record(
      HistoryRecord(
        taskId: task, projectId: nil, kind: .done, at: date("2026-12-03T18:00:00Z"), utcOffset: 0))
    try store.refreshStats(config, now: now)
    try store.record(HistoryRecord(taskId: task, projectId: nil, kind: .reopened, at: now))
    try store.writer.write {
      try $0.execute(
        sql: """
          CREATE TEMP TRIGGER failRebuild BEFORE INSERT ON statBucket
          BEGIN SELECT RAISE(ABORT, 'write failed'); END
          """)
    }
    #expect(throws: DatabaseError.self) {
      try store.refreshStats(config, now: now, forceRebuild: true)
    }
    #expect(try done(store, day) == 1)
    try store.writer.write { try $0.execute(sql: "DROP TRIGGER failRebuild") }
    try store.refreshStats(config, now: now)
    #expect(try done(store, day) == 0)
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

  @Test func csvAddsEachStreakAtTheEndOfEveryPeriodAfterTheCachedRows() throws {
    let store = try seeded()
    for day in ["07", "08"] {
      try store.record(
        HistoryRecord(
          taskId: task, projectId: nil, kind: .done, at: date("2026-12-\(day)T10:00:00Z")))
    }
    let now = date("2026-12-09T10:00:00Z")
    let streaks = try store.streaks(
      config: config(), now: now, workDays: [2, 3, 4, 5, 6], holidays: [])
    let lines = try store.statsCSV(config: config(), now: now, streaks: streaks)
      .dropFirst().components(separatedBy: "\r\n")
    #expect(
      lines.contains(
        "day,2026-12-07,2026-12-07,streak.taskDone.current,all,,,1,days,false,2026-12-07"))
    #expect(
      lines.contains("day,2026-12-08,2026-12-08,streak.taskDone.best,all,,,2,days,false,2026-12-07")
    )
    // Today is still open, so the week stands at Tuesday's run.
    #expect(
      lines.contains(
        "week,2026-12-07,2026-12-13,streak.taskDone.current,all,,,2,days,true,2026-12-07"))
    #expect(
      lines.contains("year,2026-01-01,2026-12-31,streak.taskDone.best,all,,,2,days,true,2026-12-07")
    )
    #expect(
      lines.contains(
        "week,2026-12-07,2026-12-13,streak.weeklyReview.current,all,,,0,weeks,true,2026-12-07"))
    #expect(!lines.contains { $0.hasPrefix("day,") && $0.contains("streak.weeklyReview") })
    // Streak rows follow the cached metrics of the same period.
    let tuesday = lines.filter { $0.hasPrefix("day,2026-12-08,") }
    #expect(tuesday.first?.contains("streak.") == false)
    #expect(tuesday.filter { $0.contains(",streak.") } == Array(tuesday.suffix(6)))
  }

  @Test func aFinishedMonthKeepsItsWeeklyReviewStandingWhileTheNextWeekIsUnderWay() throws {
    let store = try Store.inMemory()
    // Monday weeks: reviews on Monday 21 Dec and on Friday 1 Jan, in the week of 28 Dec.
    for day in ["2026-12-21", "2027-01-01"] {
      let at = date("\(day)T10:00:00Z")
      try store.logRitual(.weeklyReview, trigger: at, outcome: .done, at: at)
    }
    func row(_ period: String, at now: String) throws -> String? {
      let now = date(now)
      let streaks = try store.streaks(
        config: config(), now: now, workDays: [2, 3, 4, 5, 6], holidays: [])
      return try store.statsCSV(config: config(), now: now, streaks: streaks)
        .components(separatedBy: "\r\n")
        .first { $0.hasPrefix(period) && $0.contains(",streak.weeklyReview.current,") }
    }
    // Partial because data starts on 21 December.
    let december =
      "month,2026-12-01,2026-12-31,streak.weeklyReview.current,all,,,1,weeks,true,2026-12-21"
    #expect(try row("month,2026-12-01", at: "2027-01-01T12:00:00Z") == december)
    #expect(try row("month,2026-12-01", at: "2027-01-04T12:00:00Z") == december)
    #expect(
      try row("month,2027-01-01", at: "2027-01-01T12:00:00Z")
        == "month,2027-01-01,2027-01-31,streak.weeklyReview.current,all,,,2,weeks,true,2026-12-21")
  }

  @Test func csvKeepsItsHeaderAndMarksOpenPeriodsPartial() throws {
    let store = try seeded()
    try store.record(
      HistoryRecord(taskId: task, projectId: nil, kind: .done, at: date("2026-12-08T10:00:00Z")))
    let csv = try store.statsCSV(config: config(), now: date("2026-12-09T10:00:00Z"))
    let lines = csv.dropFirst().components(separatedBy: "\r\n")
    // Columns are only ever added at the end; old files and scripts depend on this order.
    #expect(
      lines[0] == "period,start,end,metric,group,group_id,group_name,value,unit,partial,data_start")
    #expect(lines.contains("week,2026-12-07,2026-12-13,tasks.done,all,,,1,count,true,2026-12-08"))
    #expect(lines.contains("day,2026-12-08,2026-12-08,tasks.done,all,,,1,count,false,2026-12-08"))
    #expect(
      lines.contains(
        "week,2026-12-07,2026-12-13,tasks.done,area,\(work.id.uuidString),Work,1,count,true,2026-12-08"
      ))
    #expect(csv.hasPrefix("\u{FEFF}"))
  }

  @Test func reportAndCSVKeepSourceStartsAcrossPeriods() throws {
    let store = try seeded()
    let now = date("2026-12-15T10:00:00Z")
    try store.record(
      HistoryRecord(taskId: task, projectId: nil, kind: .captured, at: date("2026-12-07T10:00:00Z"))
    )
    try store.record(
      HistoryRecord(taskId: task, projectId: nil, kind: .done, at: date("2026-12-08T10:00:00Z")))
    try store.writer.write { db in
      try db.execute(
        sql: "UPDATE statMeta SET value = ? WHERE key = 'newEventsSince'",
        arguments: [date("2026-12-09T10:00:00Z")])
      try Store.sample(
        db, day: LocalDay(iso: "2026-12-10")!, metric: StatMetric.inboxSample, 0, at: now)
    }
    let report = try store.statsReport(.week, offset: -1, config: config(), now: now)
    #expect(report.dataStart?.iso == "2026-12-07")
    #expect(report.dataStart(for: ["tasks.done"])?.iso == "2026-12-07")
    #expect(report.dataStart(for: StatsReport.delayedParts)?.iso == "2026-12-09")
    #expect(report.dataStart(for: ["inbox.size.end"])?.iso == "2026-12-10")
    #expect(report.dataStart(for: ["calendar.commitments"]) == nil)
    let earlier = date("2026-12-08T12:00:00Z")
    let beforeTracking = try store.statsReport(.week, config: config(), now: earlier)
    #expect(beforeTracking.dataStart(for: ["tasks.clarified"]) == nil)
    let earlyCSV = try store.statsCSV(config: config(), now: earlier)
    #expect(earlyCSV.contains("week,2026-12-07,2026-12-13,tasks.clarified,all,,,,count,true,\r\n"))
    let streaks = try store.streaks(
      config: config(), now: now, workDays: [2, 3, 4, 5, 6], holidays: [])
    let lines = try store.statsCSV(config: config(), now: now, streaks: streaks)
      .components(separatedBy: "\r\n")
    #expect(lines.contains("week,2026-12-07,2026-12-13,tasks.done,all,,,1,count,false,2026-12-07"))
    #expect(
      lines.contains("week,2026-12-07,2026-12-13,tasks.clarified,all,,,0,count,true,2026-12-09"))
    #expect(
      lines.contains("week,2026-12-07,2026-12-13,inbox.size.end,all,,,0,count,true,2026-12-10"))
    #expect(lines.contains("week,2026-12-07,2026-12-13,calendar.commitments,all,,,,count,false,"))
    #expect(
      lines.contains("day,2026-12-07,2026-12-07,inbox.size.end,all,,,,count,false,2026-12-10"))
    #expect(
      lines.contains(
        "week,2026-12-07,2026-12-13,streak.weeklyReview.best,all,,,0,weeks,true,2026-12-08"))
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
    #expect(
      incremental.contains("day,2026-12-06,2026-12-06,tasks.done,all,,,0,count,false,2026-12-01"))
    try store.writer.write { try $0.execute(sql: "DELETE FROM statMeta WHERE key = 'fingerprint'") }
    #expect(try store.statsCSV(config: config, now: now) == incremental)
  }

  @Test func anUpdateOnTheFirstDayAddsNoPeriodsBeforeTheData() throws {
    let store = try Store.inMemory()
    let now = date("2026-12-09T12:00:00Z")
    try store.record(
      HistoryRecord(taskId: nil, projectId: nil, kind: .captured, at: date("2026-12-01T09:00:00Z")))
    try store.refreshStats(config, now: now)
    let fresh = try store.statsCSV(config: config, now: now)
    try store.record(
      HistoryRecord(taskId: nil, projectId: nil, kind: .done, at: date("2026-12-01T10:00:00Z")))
    try store.refreshStats(config, now: now)
    let updated = try store.statsCSV(config: config, now: now)
    #expect(fresh.contains("day,2026-12-01,"))
    #expect(!updated.contains("day,2026-11-30,") && !updated.contains("month,2026-11-01,"))
  }

  @Test func aReportOnThePeriodsLastDayIsUnfinishedAndShowsDataStartingThatDay() throws {
    let store = try Store.inMemory()
    let sunday = date("2026-12-13T12:00:00Z")
    try store.record(HistoryRecord(taskId: nil, projectId: nil, kind: .captured, at: sunday))
    let report = try store.statsReport(.week, config: config, now: sunday)
    #expect(!report.finished)
    #expect(report.starts[.log] == LocalDay(iso: "2026-12-13"))
    #expect(
      try store.statsCSV(config: config, now: sunday).contains(
        "day,2026-12-13,2026-12-13,tasks.captured,all,,,1,count,true,2026-12-13"))
    #expect(try store.statsReport(.week, offset: -1, config: config, now: sunday).finished)
    #expect(throws: StatsOffsetError.self) {
      try store.statsReport(.week, offset: 1, config: config, now: sunday)
    }
    #expect(throws: StatsOffsetError.self) {
      try store.statsReport(.week, offset: -521, config: config, now: sunday)
    }
  }

  @Test(arguments: ["history", "ritualLog", "goalCheckIn"])
  func theLogStartsOnTheDayItsFirstRowHadWhereItWasLogged(table: String) throws {
    let store = try Store.inMemory()
    let late = date("2026-12-07T23:30:00Z")
    switch table {
    case "history":
      try store.record(HistoryRecord(taskId: nil, projectId: nil, kind: .captured, at: late))
    case "ritualLog":
      try store.logRitual(.shutdown, trigger: late, outcome: .done, at: late)
    default:
      let saved = date("2026-12-09T09:00:00Z")
      let area = Area(name: "Home", kind: .personal, weeklyHours: 10)
      let goal = Goal(name: "Run", areaID: area.id, horizon: .thisYear)
      try store.save(AreaRecord(area, at: saved), at: saved)
      try store.save(GoalRecord(goal, at: saved), at: saved)
      try store.record(GoalCheckIn(goalID: goal.id, rating: .onTrack, at: late))
    }
    // Logged an hour east of the zone the stats use: already Tuesday there.
    try store.writer.write { try $0.execute(sql: "UPDATE \(table) SET utcOffset = 3600") }
    let report = try store.statsReport(.week, config: config, now: date("2026-12-09T12:00:00Z"))
    #expect(report.starts[.log] == LocalDay(iso: "2026-12-08"))
  }

  @Test func pickActionsTrackedBeforeTheLogStartWithTheLog() throws {
    let store = try Store.inMemory()
    try store.writer.write {
      try $0.execute(
        sql: "UPDATE statMeta SET value = ? WHERE key = 'pickActionsSince'",
        arguments: [date("2026-11-01T00:00:00Z")])
    }
    try store.record(
      HistoryRecord(taskId: nil, projectId: nil, kind: .captured, at: date("2026-12-08T09:00:00Z")))
    let report = try store.statsReport(.week, config: config, now: date("2026-12-09T12:00:00Z"))
    #expect(report.starts[.pickActions] == LocalDay(iso: "2026-12-08"))
  }

  @Test func csvWritesWholeNumbersWithoutAFractionUntilTheyGetHuge() {
    #expect(Store.csvNumber(-3) == "-3")
    #expect(Store.csvNumber(2.5) == "2.5")
    #expect(Store.csvNumber(999_999_999_999_999) == "999999999999999")
    #expect(Store.csvNumber(1e15) == "1000000000000000.0")
    #expect(Store.csvNumber(1e20) == "1e+20")
  }

  @Test func csvTurnsFormulasIntoTextButKeepsNumbers() {
    #expect(Store.csvField("=HYPERLINK(\"x\")") == "\"'=HYPERLINK(\"\"x\"\")\"")
    #expect(Store.csvField("@SUM(A1)") == "'@SUM(A1)")
    #expect(Store.csvField("+1 call") == "'+1 call")
    #expect(Store.csvField("-3") == "-3")
    #expect(Store.csvField("-2.5") == "-2.5")
    #expect(Store.csvField("Plan = done") == "Plan = done")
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
      previousValues: before, starts: [.log: day])
  }

  @Test func aMissShowsInAFirstWeekWithNothingToCompare() {
    let first = report(["deadlines.missed": 1, "tasks.done": 3], [:])
    #expect(first.highlights == [.done, .deadlinesMissed])
    // Missed the week before as well: a missed deadline still keeps its card.
    let again = report(["deadlines.missed": 1], ["deadlines.missed": 2])
    #expect(again.highlights == [.deadlinesMissed])
  }

  @Test func aMissedDeadlineKeepsTheLastOfThreeCards() {
    let full = report(
      [
        "tasks.done": 12, "goals.achieved": 1, "deadlines.missed": 1, "appointments.missed": 1,
        "plan.kept": 9, "plan.planned": 10,
      ],
      ["deadlines.missed": 3, "appointments.missed": 0, "plan.kept": 5, "plan.planned": 10])
    #expect(full.highlights == [.done, .goalsAchieved, .deadlinesMissed])
    // A missed appointment after one the week before is not new, so the change takes the slot.
    let appointments = report(
      ["tasks.done": 12, "appointments.missed": 1, "plan.kept": 9, "plan.planned": 10],
      ["appointments.missed": 1, "plan.kept": 5, "plan.planned": 10])
    #expect(appointments.highlights == [.done, .planKept])
  }

  @Test func highlightsShowAtMostThreeWithRoomForANewMiss() {
    let plans: [String: Double?] = [
      "plan.kept": 8, "plan.planned": 10, "picks.finished": 6, "picks.shown": 10,
    ]
    let before: [String: Double?] = [
      "plan.kept": 5, "plan.planned": 10, "picks.finished": 5, "picks.shown": 10,
    ]
    let r = report(plans.merging(["tasks.done": 3, "goals.achieved": 1]) { $1 }, before)
    #expect(r.percent("plan.kept", "plan.planned") == 80)
    #expect(r.percent("plan.kept", "plan.planned", previous: true) == 50)
    // Plan kept moved 30 points and Now picks 10: the bigger change wins the third place.
    #expect(r.highlights == [.done, .goalsAchieved, .planKept])
    // A new miss takes the third place instead.
    let missed = report(
      plans.merging(["tasks.done": 3, "goals.achieved": 1, "appointments.missed": 1]) { $1 },
      before)
    #expect(missed.highlights == [.done, .goalsAchieved, .appointmentsMissed])
    // Without goals achieved, revisited projects show in their place.
    let recovered = report(["projects.recovered": 2], [:])
    #expect(recovered.highlights == [.projectsRecovered])
  }

  @Test func aChangeOfExactlyTenPointsShowsAndPlanKeptWinsATie() {
    let before: [String: Double?] = [
      "plan.kept": 5, "plan.planned": 10, "picks.finished": 5, "picks.shown": 10,
    ]
    let picks = report(
      ["plan.kept": 5, "plan.planned": 10, "picks.finished": 6, "picks.shown": 10], before)
    #expect(picks.highlights == [.picksFinished])
    let both = report(
      ["plan.kept": 7, "plan.planned": 10, "picks.finished": 7, "picks.shown": 10], before)
    #expect(both.highlights == [.planKept])
  }

  @Test func aShareOfNothingPlannedHasNoValue() {
    let r = report(["plan.kept": 0, "plan.planned": 0], ["plan.kept": 1, "plan.planned": 4])
    #expect(r.percent("plan.kept", "plan.planned") == nil)
    #expect(r.percent("plan.kept", "plan.planned", previous: true) == 25)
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
