import Foundation
import TaskPriorityCore
import TaskPriorityStore
import Testing

@testable import TaskPriorityApple

private let calendar: Calendar = {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: "UTC")!
  calendar.firstWeekday = 2
  return calendar
}()

private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
  calendar.date(
    from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

/// Monday 7 Dec 2026, 10:00 UTC.
private let now = at(2026, 12, 7, 10)

private final class Counter: @unchecked Sendable { var value = 0 }

@Suite struct FakeBridgeTests {
  let file = FileManager.default.temporaryDirectory
    .appendingPathComponent(UUID().uuidString).appendingPathComponent("fake.json")

  func open() throws -> FakeBridge {
    try FakeBridge(fileURL: file, calendar: calendar, clock: { now })
  }

  @Test func historicalDaysOffFollowCalendarAndOccurrenceChanges() throws {
    let bridge = try open()
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let cache = CalendarDaysOff(bridge: bridge)
    let start = at(2017, 12, 1)
    let first = at(2018, 1, 1)
    let last = at(2026, 12, 7)
    var data = bridge.current
    data.events = [
      .init(
        id: "old", calendarID: "work", title: "Holiday", start: first, end: at(2018, 1, 2),
        isAllDay: true),
      .init(
        id: "leave", calendarID: "home", title: "Leave", start: last, end: at(2026, 12, 9),
        isAllDay: true),
    ]
    try bridge.replace(with: data)
    var context = EngineContext(now: now, calendar: calendar)
    func days() -> Set<Date> { Set(cache.days(since: start, context: context).map(\.day)) }
    #expect(days() == [first, last])
    context.now = at(2026, 12, 7, 15)
    #expect(days() == [first, last])
    context.commitmentCalendarIDs = ["work"]
    #expect(days() == [first])
    context.classifications["leave"] = .timeOff
    #expect(days() == [first, last])
    context.marks[OccurrenceKey(externalIdentifier: "old", occurrenceDate: first)] = .skipped
    #expect(days() == [last])
    context.now = at(2026, 12, 8)
    #expect(days() == [last, at(2026, 12, 8)])
    data.events.removeLast()
    try bridge.replace(with: data)
    #expect(days().isEmpty)
    context.marks = [:]
    #expect(cache.days(since: at(2019, 1, 1), context: context).isEmpty)
    #expect(days() == [first])
  }

  @Test func fakeLocationsNeverRequestLiveRoutes() throws {
    let bridge = try open()
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let interval = DateInterval(start: now, end: at(2026, 12, 14))
    let events = bridge.events(in: interval)
    let workshop = try #require(events.first { $0.key.seriesID == "ev-workshop" })
    let dentist = try #require(events.first { $0.key.seriesID == "ev-dentist" })
    #expect(workshop.travelMinutes == 25)
    #expect(dentist.travelMinutes == nil)
    #expect(bridge.travelDestinations(in: interval).isEmpty)
  }

  @Test func sampleEventsRepeatByTheirRules() throws {
    let bridge = try open()
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let week = bridge.events(in: DateInterval(start: at(2026, 12, 7), end: at(2026, 12, 14)))
    #expect(
      week.filter { $0.title == "Team standup" }.map(\.start)
        == (7...11).map { at(2026, 12, $0, 9, 30) })
    #expect(week.filter { $0.title == "1:1 with Marta" }.map(\.start) == [at(2026, 12, 8, 11)])
    let holiday = try #require(week.first { $0.title == "Immaculate Conception" })
    #expect(holiday.isAllDay && holiday.isRecurring)
    #expect(holiday.start == at(2026, 12, 8) && holiday.end == at(2026, 12, 9))
    #expect(week.first { $0.title == "Ana's birthday" }?.start == at(2026, 12, 10))
    #expect(week.first { $0.title == "Optional: all hands" }?.isDeclined == true)
    #expect(!week.contains { $0.title == "Mum's birthday" })

    let nextYear = bridge.events(in: DateInterval(start: at(2027, 12, 6), end: at(2027, 12, 13)))
    let birthday = try #require(nextYear.first { $0.title == "Ana's birthday" })
    #expect(birthday.start == at(2027, 12, 10) && birthday.key.seriesID == "ev-bday-ana")
    #expect(!nextYear.contains { $0.title == "Quarterly planning" })

    // Weeks that start on Sunday must not move the Tuesday 1:1 to Monday.
    var sundayFirst = calendar
    sundayFirst.firstWeekday = 1
    let oneOnOne = try #require(
      FakeData.sample(now: now, calendar: sundayFirst).events.first { $0.id == "ev-one-on-one" })
    #expect(sundayFirst.component(.weekday, from: oneOnOne.start) == 3)
  }

  @Test func writesPersistInTheFile() async throws {
    let bridge = try open()
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let changes = Counter()
    let token = bridge.observeChanges { changes.value += 1 }
    defer { NotificationCenter.default.removeObserver(token) }

    let stamps = try bridge.createReminder(title: "Buy stamps", notes: "", listID: "list-errands")
    try bridge.updateReminder(id: "rem-tap", title: nil, notes: nil, listID: "list-errands")
    try bridge.setCompleted(id: "rem-roadmap", true)
    // Weekly on Sunday, due Sunday 13 Dec 09:00.
    try bridge.setCompleted(id: "rem-plants", true)
    // Every two weeks, due Wednesday 9 Dec 19:00.
    try bridge.setCompleted(id: "rem-mum", true)
    #expect(throws: FakeBridge.FakeError.listNotFound("nope")) {
      try bridge.createReminder(title: "Lost", notes: "", listID: "nope")
    }
    #expect(changes.value == 5)

    let entries = await (try open()).reminderEntries()
    let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    #expect(byID[stamps]?.listID == "list-errands" && byID[stamps]?.title == "Buy stamps")
    #expect(byID["rem-tap"]?.listID == "list-errands")
    #expect(byID["rem-roadmap"]?.isCompleted == true)
    #expect(byID["rem-roadmap"]?.completionDate == now)
    #expect(byID["rem-plants"]?.isCompleted == false)
    #expect(byID["rem-plants"]?.due == .time(at(2026, 12, 20, 9)))
    #expect(byID["rem-mum"]?.due == .time(at(2026, 12, 23, 19)))
    let done = entries.filter { $0.title == "Water the plants" && $0.isCompleted }
    #expect(done.count == 1 && done[0].id != "rem-plants")
    #expect(!entries.contains { $0.title == "Lost" })
  }

  /// A sync requested while onboarding saves its list roles, as a change notification would,
  /// waits until they are all saved, so it can't import a mapped list's reminders into the inbox.
  @Test func syncDuringPrepareWaitsForAllRoles() async throws {
    let bridge = try open()
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let store = try Store.inMemory()
    let sync = SyncService(
      bridge: bridge, store: store,
      snapshots: SnapshotStore(directory: file.deletingLastPathComponent()))
    let home = Area(name: "Home", kind: .personal, weeklyHours: 10)
    let errands = Project(name: "Errands", areaID: home.id, share: 0.1)
    try store.save(AreaRecord(home, at: now), at: now)
    let midway = Counter()

    let report = try await sync.syncNow(now: now, importAsNext: ["list-home", "list-errands"]) {
      try store.save(AreaRecord(home, reminderListID: "list-home", at: now), at: now)
      if try await sync.syncNow(now: now) != nil { midway.value += 1 }
      try store.save(ProjectRecord(errands, reminderListID: "list-errands", at: now), at: now)
    }

    #expect(midway.value == 0)
    #expect(report?.result.imported.count == 7)
    // The sync requested midway runs after this one, with every role saved.
    try await sync.syncNow(now: now)
    let tasks = try store.tasks()
    #expect(tasks.filter { $0.status == .inbox }.map(\.title) == [])
    #expect(tasks.filter { $0.status == .next }.count == 7)
  }

  /// An all-day busy invite from the year 1000 counts only the days since the stats start, so
  /// reading days off stays quick.
  @Test func aDayOffSpanningCenturiesCountsOnlyFromTheStart() throws {
    let bridge = try open()
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    var data = bridge.current
    data.events = [
      .init(
        id: "forever", calendarID: "work", title: "Away", start: at(1000, 1, 1),
        end: at(2026, 12, 3), isAllDay: true)
    ]
    try bridge.replace(with: data)
    let days = CalendarDaysOff(bridge: bridge)
      .days(since: at(2026, 12, 1), context: EngineContext(now: now, calendar: calendar))
    #expect(days.map(\.day) == [at(2026, 12, 1), at(2026, 12, 2)])
  }

  /// A huge INTERVAL, as copied or hand-edited data can hold, neither traps nor spins on Done.
  @Test func aHugeRepeatIntervalCompletesQuickly() throws {
    let bridge = try open()
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    var data = bridge.current
    data.reminders.append(
      .init(
        id: "rem-rare", listID: "list-home", title: "Rare",
        due: ["year": 2026, "month": 12, "day": 7],
        recurrence: "FREQ=YEARLY;INTERVAL=9223372036854775807"))
    try bridge.replace(with: data)
    let started = Date()
    try bridge.setCompleted(id: "rem-rare", true)
    #expect(Date().timeIntervalSince(started) < 5)
  }

  @Test func doneRoutineHidesUntilItsNextDateThenComesBack() async throws {
    let bridge = try open()
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    var data = bridge.current
    data.reminders.append(
      .init(
        id: "rem-recycling", listID: "list-home", title: "Take out the recycling",
        due: ["year": 2026, "month": 12, "day": 7], recurrence: "FREQ=WEEKLY;BYDAY=MO"))
    try bridge.replace(with: data)
    let store = try Store.inMemory()
    let home = Area(name: "Home", kind: .personal, weeklyHours: 10)
    try store.save(AreaRecord(home, reminderListID: "list-home", at: now), at: now)
    let sync = SyncService(
      bridge: bridge, store: store,
      snapshots: SnapshotStore(directory: file.deletingLastPathComponent()))
    let service = TaskService(store: store, reminders: bridge)
    func eligible(at date: Date) throws -> Bool {
      let task = try #require(try store.task(reminderID: "rem-recycling"))
      let context = try store.engineContext(
        now: date, calendar: calendar, workHours: [], events: [])
      return context.isEligibleNow(try #require(task.item))
    }

    try await sync.syncNow(now: now, importAsNext: ["list-home"])
    var routine = try #require(try store.task(reminderID: "rem-recycling"))
    #expect(routine.status == .next && routine.deferUntil == at(2026, 12, 7))
    #expect(try eligible(at: now))
    routine.estimateLikely = 15
    try store.save(routine, at: now)
    func done() throws -> [HistoryRecord] {
      try store.history(since: .distantPast).filter { $0.taskId == routine.id && $0.kind == .done }
    }

    try service.complete(routine.id, now: now)
    try await sync.syncNow(now: now)
    let next = try #require(try store.task(reminderID: "rem-recycling"))
    #expect(next.status == .next && next.deferUntil == at(2026, 12, 14) && next.deadline == nil)
    #expect(try !eligible(at: now))
    #expect(try !eligible(at: at(2026, 12, 13, 23)))
    #expect(try eligible(at: at(2026, 12, 14, 8)))
    // The completed copy Reminders leaves behind is not imported as another task.
    #expect(try store.tasks().filter { $0.title == "Take out the recycling" }.count == 1)
    #expect(try done().count == 1)

    // Completed in Reminders itself: the work is recorded once, and the routine moves on.
    try bridge.setCompleted(id: "rem-recycling", true)
    try await sync.syncNow(now: now)
    try await sync.syncNow(now: now)
    #expect(try store.task(reminderID: "rem-recycling")?.deferUntil == at(2026, 12, 21))
    #expect(try done().map(\.minutes) == [15, 15])
    #expect(try store.tasks().filter { $0.title == "Take out the recycling" }.count == 1)

    // Dropped as a skip: this occurrence is completed and the routine returns on its next date.
    try service.setStatus(routine.id, .dropped, now: now)
    try await sync.syncNow(now: now)
    let skipped = try #require(try store.task(reminderID: "rem-recycling"))
    #expect(skipped.status == .next && skipped.deferUntil == at(2026, 12, 28))
    // The skipped occurrence's completed copy is not work done.
    #expect(try done().count == 2)

    // Stopped: the reminder is completed without its repeat rule, kept, and stays dropped.
    try service.stopRoutine(routine.id, now: now)
    try await sync.syncNow(now: now)
    let stopped = try #require(bridge.current.reminders.first { $0.id == "rem-recycling" })
    #expect(stopped.isCompleted && stopped.recurrence == nil && !bridge.isRepeating(id: stopped.id))
    #expect(try store.task(reminderID: "rem-recycling")?.status == .dropped)
    #expect(bridge.current.reminders.filter { $0.title == "Take out the recycling" }.count == 4)
  }

  @Test func restoreRecreatesMissingRemindersOnce() async throws {
    let bridge = try open()
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let snapshot = await bridge.snapshot(reason: "test", at: now)
    var data = bridge.current
    data.reminders.removeAll { $0.id == "rem-ink" }
    try bridge.replace(with: data)

    let first = try bridge.restoreMissing(from: snapshot)
    #expect(first.restored == [.init(title: "Buy printer ink", list: "Errands")])
    let restoredID = try #require(first.mapping["rem-ink"])
    #expect(bridge.current.reminders.first { $0.id == restoredID }?.listID == "list-errands")
    // The snapshot still has the old identifier; restoring again must not add a second copy.
    #expect(try bridge.restoreMissing(from: snapshot).restored.isEmpty)
    #expect(bridge.current.reminders.filter { $0.title == "Buy printer ink" }.count == 1)
  }

  @Test func restoreKeepsRepeatRules() async throws {
    let bridge = try open()
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    var snapshot = await bridge.snapshot(reason: "test", at: now)
    let home = try #require(snapshot.lists.firstIndex { $0.identifier == "list-home" })
    let due = ["year": 2026, "month": 12, "day": 8, "hour": 9]
    snapshot.lists[home].reminders += [
      .init(
        identifier: "gone-tuesday", title: "Pay rent", dueDateComponents: due,
        recurrenceRules: ["EKRecurrenceRule <0x791ec34180> RRULE FREQ=MONTHLY;INTERVAL=1;BYDAY=2TU"]
      ),
      .init(identifier: "gone-undated", title: "Stretch", recurrenceRules: ["FREQ=DAILY"]),
      .init(
        identifier: "gone-hourly", title: "Drink water", dueDateComponents: due,
        recurrenceRules: ["FREQ=HOURLY;INTERVAL=1"]),
    ]
    var data = bridge.current
    let plants = try #require(data.reminders.first { $0.id == "rem-plants" })
    data.reminders.removeAll { $0.id == "rem-plants" }
    try bridge.replace(with: data)

    let result = try bridge.restoreMissing(from: snapshot)
    // EventKit refuses a repeating reminder without a due date, and has no hourly repeat.
    #expect(result.recurrenceDropped == ["Stretch", "Drink water"])
    func restored(_ id: String) throws -> FakeData.Reminder {
      let newID = try #require(result.mapping[id])
      return try #require(bridge.current.reminders.first { $0.id == newID })
    }
    #expect(try restored("gone-tuesday").recurrence == "FREQ=MONTHLY;INTERVAL=1;BYDAY=2TU")
    #expect(try restored("gone-undated").recurrence == nil)
    let restoredPlants = try restored("rem-plants")
    #expect(
      restoredPlants.recurrence.flatMap { RecurrenceRule($0) }
        == RecurrenceRule("FREQ=WEEKLY;BYDAY=SU"))
    #expect(restoredPlants.due == plants.due)
    // The restored series still advances: Sunday 13 Dec moves to Sunday 20 Dec.
    try bridge.setCompleted(id: restoredPlants.id, true)
    #expect(
      bridge.current.reminders.first { $0.id == restoredPlants.id }?.due
        == ComponentsCoding.dictionary(
          calendar.dateComponents([.year, .month, .day, .hour, .minute], from: at(2026, 12, 20, 9)))
    )
  }
}
