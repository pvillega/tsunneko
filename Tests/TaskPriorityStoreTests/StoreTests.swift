import Foundation
import TaskPriorityCore
import Testing

@testable import TaskPriorityStore

private let calendar: Calendar = {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: "UTC")!
  calendar.firstWeekday = 2
  return calendar
}()

/// Monday 7 Dec 2026 plus `day` days, at `hour`.
private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
  calendar.date(
    from: DateComponents(year: 2026, month: 12, day: 7 + day, hour: hour, minute: minute))!
}

@Suite struct StoreTests {
  @Test func migratesAFileDatabaseAndReopensIt() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = dir.appendingPathComponent("tp.sqlite").path
    let area = Area(name: "Work", kind: .work, weeklyHours: 40)
    try Store(path: path).save(AreaRecord(area, at: at(0, 9)), at: at(0, 9))
    #expect(try Store(path: path).areas().map(\.area) == [area])
  }

  @Test func roundTripsEveryModelAndSoftDeletes() throws {
    let store = try Store.inMemory()
    let now = at(0, 9)
    let work = Area(name: "Work", kind: .work, weeklyHours: 40)
    let goal = Goal(
      name: "Get certified", doneWhen: "Certificate in hand", why: "Lead the platform team",
      obstacle: "Evenings fill up", areaID: work.id, horizon: .nextTwoYears, targetYear: 2027)
    let project = Project(
      name: "Course", areaID: work.id, share: 0.25,
      windows: [
        .weekly(weekdays: [3, 5], startMinute: 19 * 60, endMinute: 21 * 60),
        .interval(DateInterval(start: at(0, 0), end: at(14, 0))),
      ], goalID: goal.id)
    let task = TaskItem(
      title: "Watch lecture", areaID: work.id, projectID: project.id, createdAt: at(-1, 8),
      deferUntil: at(1, 9), snoozedUntil: at(1, 10), deadline: at(5, 17), time: at(1, 19),
      timedKind: .appointment, estimate: EstimateRange(min: 30, likely: 45, max: 90), planRank: 3)
    try store.save(AreaRecord(work, reminderListID: "L1", at: now), at: now)
    try store.save(GoalRecord(goal, at: now), at: now)
    try store.save(ProjectRecord(project, reminderListID: "L2", at: now), at: now)
    let older = GoalCheckIn(goalID: goal.id, rating: .slow, at: at(-7, 15))
    let newer = GoalCheckIn(goalID: goal.id, rating: .onTrack, note: "Module 2 done", at: now)
    try store.record(older)
    try store.record(newer)
    var record = TaskRecord(task, reminderID: "R1", notes: "n", at: now)
    record.waitingFor = "Ana"
    try store.save(record, at: now)

    #expect(try store.areas().map(\.area) == [work])
    #expect(try store.projects().map(\.project) == [project])
    #expect(try store.goals().map(\.goal) == [goal])
    #expect(try store.checkIns() == [newer, older])
    #expect(try store.task(reminderID: "R1")?.item == task)
    #expect(try store.task(id: task.id)?.waitingFor == "Ana")

    // An inbox item has no reminder yet.
    let inbox = TaskItem(title: "Idea", areaID: work.id, status: .inbox, createdAt: now)
    try store.save(TaskRecord(inbox, at: now), at: now)
    #expect(try store.tasks(statuses: [.inbox]).map(\.title) == ["Idea"])

    try store.softDelete("task", id: inbox.id, at: at(0, 10))
    #expect(try store.tasks().map(\.title) == ["Watch lecture"])
    // Still there, only hidden (Q4).
    #expect(try store.task(id: inbox.id)?.deletedAt == at(0, 10))
  }

  @Test func anEditedGoalKeepsWhenItWasCreated() throws {
    let store = try Store.inMemory()
    let health = Area(name: "Health", kind: .personal, weeklyHours: 4)
    try store.save(AreaRecord(health, at: at(0, 9)), at: at(0, 9))
    let goal = Goal(name: "Run a 10k", areaID: health.id, horizon: .nextTwoYears)
    try store.save(GoalRecord(goal, at: at(0, 9)), at: at(0, 9))
    var edited = goal
    edited.name = "Run a half marathon"
    var record = try #require(try store.goals().first)
    record.apply(edited)
    try store.save(record, at: at(2, 9))
    let saved = try #require(try store.goals().first)
    #expect(saved.goal == edited)
    #expect(saved.createdAt == at(0, 9))
  }

  @Test func tasksCreatedTogetherComeBackInTitleOrder() throws {
    let store = try Store.inMemory()
    let now = at(0, 9)
    let work = Area(name: "Work", kind: .work, weeklyHours: 40)
    try store.save(AreaRecord(work, at: now), at: now)
    // Ids sort the opposite way to the titles, so ordering by id would reverse them.
    for (id, title) in [
      ("00000000-0000-0000-0000-000000000003", "Buy ink"),
      ("00000000-0000-0000-0000-000000000002", "Call Ana"),
      ("00000000-0000-0000-0000-000000000001", "Draft roadmap"),
    ].reversed() {
      let task = TaskItem(
        id: UUID(uuidString: id)!, title: title, areaID: work.id, status: .inbox, createdAt: now)
      try store.save(TaskRecord(task, at: now), at: now)
    }
    let earlier = TaskItem(title: "Zip files", areaID: work.id, status: .inbox, createdAt: at(0, 8))
    try store.save(TaskRecord(earlier, at: at(0, 8)), at: at(0, 8))
    #expect(
      try store.tasks().map(\.title) == ["Zip files", "Buy ink", "Call Ana", "Draft roadmap"])
  }

  @Test func historyFeedsStarvationInputs() throws {
    let store = try Store.inMemory()
    let work = Area(name: "Work", kind: .work, weeklyHours: 40)
    let alpha = UUID()
    let beta = UUID()
    try store.save(AreaRecord(work, at: at(0, 0)), at: at(0, 0))
    for id in [alpha, beta] {
      let project = Project(id: id, name: "\(id)", areaID: work.id, share: 0.5)
      try store.save(ProjectRecord(project, at: at(0, 0)), at: at(0, 0))
    }
    let entries: [(UUID, HistoryRecord.Kind, Date, Int)] = [
      (alpha, .worked, at(-3, 10), 120),  // last week: counts for lastWorked, not minutes
      (alpha, .done, at(1, 11), 30),
      (alpha, .snoozed, at(2, 11), 0),  // not work
      (beta, .worked, at(-4, 10), 60),
      (beta, .worked, at(0, 10), 45),
    ]
    for (project, kind, date, minutes) in entries {
      try store.record(
        HistoryRecord(taskId: nil, projectId: project, kind: kind, at: date, minutes: minutes))
    }
    #expect(try store.lastWorked() == [alpha: at(1, 11), beta: at(0, 10)])
    #expect(try store.minutesWorked(since: at(0, 0)) == [alpha: 30, beta: 45])
  }

  @Test func calendarMetadataAndHolidays() throws {
    let store = try Store.inMemory()
    let key = OccurrenceKey(externalIdentifier: "S1/RID=99", occurrenceDate: at(2, 0))
    try store.setMark(.done, for: key, at: at(2, 9))
    try store.setMark(.skipped, for: key, at: at(2, 10))
    #expect(
      try store.marks() == [
        OccurrenceKey(externalIdentifier: "S1", occurrenceDate: at(2, 0)): .skipped
      ])
    try store.setMark(nil, for: key, at: at(2, 11))
    #expect(try store.marks().isEmpty)

    try store.setClassification(.birthday, seriesID: "B1", title: "Ana", at: at(0, 9))
    #expect(try store.classifications() == ["B1": .birthday])

    try store.setHoliday(Holiday(day: at(3, 15), isHalf: true), calendar: calendar, at: at(0, 9))
    #expect(try store.holidays() == [Holiday(day: at(3, 0), isHalf: true)])
    try store.removeHoliday(on: at(3, 18), calendar: calendar)
    #expect(try store.holidays().isEmpty)
  }

  @Test func ritualLogAnswersLastActed() throws {
    let store = try Store.inMemory()
    #expect(try store.lastActed(.weeklyReview) == nil)
    try store.logRitual(.dailyPlanning, trigger: at(0, 9), outcome: .skipped, at: at(0, 9, 5))
    try store.logRitual(.dailyPlanning, trigger: at(1, 9), outcome: .done, at: at(1, 9, 20))
    #expect(try store.lastActed(.dailyPlanning) == at(1, 9, 20))
    #expect(try store.lastActed(.shutdown) == nil)
  }

  @Test func engineContextUsesStoredStateAndSkipsOrphans() throws {
    let store = try Store.inMemory()
    let now = at(2, 11)
    let work = Area(name: "Work", kind: .work, weeklyHours: 40)
    let alpha = Project(name: "Alpha", areaID: work.id, share: 0.5)
    try store.save(AreaRecord(work, at: now), at: now)
    try store.save(ProjectRecord(alpha, at: now), at: now)
    let live = TaskItem(title: "Live", areaID: work.id, projectID: alpha.id, createdAt: now)
    var orphan = TaskRecord(
      TaskItem(title: "Orphan", areaID: work.id, projectID: alpha.id, createdAt: now),
      reminderID: "gone", at: now)
    orphan.orphanedAt = now
    try store.save(TaskRecord(live, reminderID: "R", at: now), at: now)
    try store.save(orphan, at: now)
    try store.record(
      HistoryRecord(taskId: live.id, projectId: alpha.id, kind: .worked, at: at(0, 10), minutes: 50)
    )

    let context = try store.engineContext(
      now: now, calendar: calendar,
      workHours: [.weekly(weekdays: [2, 3, 4, 5, 6], startMinute: 540, endMinute: 1020)],
      events: [])
    #expect(context.tasks.map(\.title) == ["Live"])
    #expect(context.minutesWorkedThisWeek == [alpha.id: 50])
    if case .task(let pick) = context.nowView().decision {
      #expect(pick.task.title == "Live")
    } else {
      Issue.record("expected a task pick")
    }
  }
}

@Suite struct SnapshotTests {
  @Test func aFolderNotMadeYetHasNoSnapshots() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    #expect(try SnapshotStore(directory: dir).files().isEmpty)
  }

  @Test func aRestoreRebuildsOnlyRulesItCanSave() {
    let due = ["year": 2026, "month": 12, "day": 8]
    func rules(_ texts: [String], due: [String: Int]?) -> [RecurrenceRule]? {
      ReminderSnapshot.Reminder(
        identifier: "R1", title: "Water plants", dueDateComponents: due, recurrenceRules: texts
      ).restorableRules
    }
    #expect(rules([], due: nil) == [])
    #expect(rules(["FREQ=WEEKLY"], due: due) == [RecurrenceRule(frequency: .weekly)])
    // EventKit refuses a repeating reminder without a due date, and a rule it cannot build.
    #expect(rules(["FREQ=WEEKLY"], due: nil) == nil)
    #expect(rules(["FREQ=HOURLY"], due: due) == nil)
  }

  @Test func writesReadsBackIdenticallyAndKeepsTheNewestTen() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SnapshotStore(directory: dir)
    let reminder = ReminderSnapshot.Reminder(
      identifier: "R1", externalIdentifier: "X1", title: "Pay bill", notes: "Waiting on: Ana",
      url: "https://example.com", priority: 1, isCompleted: true,
      completionDate: Date(timeIntervalSince1970: 1_796_000_000.123),
      dueDateComponents: ["year": 2026, "month": 12, "day": 8, "hour": 9],
      alarmDates: [at(1, 8)], alarmOffsets: [-900], recurrenceRules: ["FREQ=WEEKLY;INTERVAL=1"])
    let first = ReminderSnapshot(
      takenAt: at(0, 9), reason: "first sync",
      lists: [.init(identifier: "L1", title: "Home", reminders: [reminder])])
    let url = try store.write(first)
    #expect(try store.read(url) == first)

    for hour in 1...11 {
      try store.write(ReminderSnapshot(takenAt: at(1, hour), reason: "bulk", lists: []))
    }
    // Other files in the folder are not snapshots.
    for name in ["notes.json", "reminders-draft.txt", ".DS_Store"] {
      try Data().write(to: dir.appendingPathComponent(name))
    }
    let files = try store.files()
    #expect(files.count == 10)
    #expect(files.allSatisfy { $0.lastPathComponent.hasPrefix("reminders-") })
    #expect(try store.read(files[0]).takenAt == at(1, 11))
    #expect(try store.read(files[9]).takenAt == at(1, 2))
  }
}
