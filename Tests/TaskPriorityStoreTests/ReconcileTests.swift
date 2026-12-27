import Foundation
import TaskPriorityCore
import Testing

@testable import TaskPriorityStore

@Suite struct ReconcileTests {
  let now = Date(timeIntervalSince1970: 1_797_000_000)
  let work = Area(name: "Work", kind: .work, weeklyHours: 40)
  let home = Area(name: "Home", kind: .personal, weeklyHours: 10)
  let alpha: Project

  init() { alpha = Project(name: "Alpha", areaID: work.id, share: 0.5) }

  var roles: [String: ListRole] {
    [
      "L-alpha": .project(alpha.id), "L-home": .area(home.id), "L-someday": .someday,
      "L-waiting": .waiting, "L-rituals": .rituals,
    ]
  }

  func seeded(_ tasks: [TaskRecord]) throws -> Store {
    let store = try Store.inMemory()
    try store.save(AreaRecord(work, at: now), at: now)
    try store.save(AreaRecord(home, at: now), at: now)
    try store.save(ProjectRecord(alpha, at: now), at: now)
    for task in tasks { try store.save(task, at: now) }
    return store
  }

  func record(_ title: String, _ reminderID: String, status: TaskItem.Status = .next) -> TaskRecord
  {
    var record = TaskRecord(
      TaskItem(title: title, areaID: work.id, projectID: alpha.id, status: status, createdAt: now),
      reminderID: reminderID, at: now)
    record.listID = "L-alpha"
    return record
  }

  func sync(_ store: Store, _ reminders: [ReminderEntry]) throws -> ReconcileResult {
    let result = try store.reconcile(
      reminders: reminders, roles: roles, projectAreas: [alpha.id: work.id], now: now)
    try store.apply(result, at: now)
    return result
  }

  @Test func unchangedRemindersChangeNothing() throws {
    let store = try seeded([record("Write report", "R1")])
    let result = try sync(
      store, [ReminderEntry(id: "R1", listID: "L-alpha", title: "Write report")])
    #expect(result.isEmpty)
  }

  @Test func aListsRoleAppliesOnlyWhenTheReminderArrivesInIt() throws {
    // Set in task-priority for a reminder that stays in the Alpha list: no project, Someday.
    var task = record("Plan the trip", "R1")
    task.projectId = nil
    task.areaId = home.id
    task.status = .someday
    let store = try seeded([task])
    let stays = try sync(
      store, [ReminderEntry(id: "R1", listID: "L-alpha", title: "Plan the trip")])
    #expect(stays.isEmpty)
    // Moved to the Waiting For list in Reminders: that role applies, and the project stays unset.
    var row = try #require(try store.task(id: task.id))
    row.status = .next
    try store.save(row, at: now)
    _ = try sync(store, [ReminderEntry(id: "R1", listID: "L-waiting", title: "Plan the trip")])
    row = try #require(try store.task(id: task.id))
    #expect(row.status == .waiting && row.projectId == nil && row.listID == "L-waiting")
  }

  @Test func aReminderMovedIntoAProjectSomedayOrWaitingListTakesThatRole() throws {
    func task(_ title: String, _ id: String, status: TaskItem.Status) -> TaskRecord {
      var task = record(title, id, status: status)
      task.projectId = nil
      task.areaId = home.id
      task.listID = "L-home"
      return task
    }
    let store = try seeded([
      task("Spec", "R1", status: .next), task("Piano", "R2", status: .next),
      task("Guitar", "R3", status: .inbox), task("Invoice", "R4", status: .next),
      task("Refund", "R5", status: .inbox),
    ])
    _ = try sync(
      store,
      [
        ReminderEntry(id: "R1", listID: "L-alpha", title: "Spec"),
        ReminderEntry(id: "R2", listID: "L-someday", title: "Piano"),
        ReminderEntry(id: "R3", listID: "L-someday", title: "Guitar"),
        ReminderEntry(id: "R4", listID: "L-waiting", title: "Invoice"),
        ReminderEntry(id: "R5", listID: "L-waiting", title: "Refund"),
      ])
    let spec = try #require(try store.task(reminderID: "R1"))
    #expect(spec.projectId == alpha.id && spec.areaId == work.id)
    #expect(try store.task(reminderID: "R2")?.status == .someday)
    #expect(try store.task(reminderID: "R3")?.status == .someday)
    #expect(try store.task(reminderID: "R4")?.status == .waiting)
    #expect(try store.task(reminderID: "R5")?.status == .waiting)
  }

  @Test func editsMovesAndCompletionInRemindersReachSQLite() throws {
    let store = try seeded([
      record("Write report", "R1"), record("Call Ana", "R2"), record("Old", "R3", status: .done),
    ])
    let completedAt = now.addingTimeInterval(-60)
    let result = try sync(
      store,
      [
        ReminderEntry(id: "R1", listID: "L-alpha", title: "Write Q4 report", notes: "draft"),
        ReminderEntry(
          id: "R2", listID: "L-home", title: "Call Ana", isCompleted: true,
          completionDate: completedAt),
        ReminderEntry(id: "R3", listID: "L-alpha", title: "Old"),
      ])
    let r1 = try #require(try store.task(reminderID: "R1"))
    #expect(r1.title == "Write Q4 report" && r1.notes == "draft")
    let r2 = try #require(try store.task(reminderID: "R2"))
    #expect(r2.status == .done && r2.areaId == home.id && r2.projectId == nil)
    let history = try store.history(since: .distantPast)
    #expect(history.filter { $0.kind == .done }.map(\.at) == [completedAt])
    #expect(try store.task(reminderID: "R3")?.status == .next)  // un-completed in Reminders
    // Un-completing in Reminders is a reopen, which cancels the done for stats.
    let r3 = try #require(try store.task(reminderID: "R3"))
    #expect(history.filter { $0.kind == .reopened }.map(\.taskId) == [r3.id])
    // The sync report counts them.
    #expect(result.completed.map(\.reminderID) == ["R2"])
    #expect(result.reopened.map(\.reminderID) == ["R3"])
  }

  /// A drop is undone by un-completing its reminder, with no date change (Q4, decided 12 Dec 2026).
  @Test func unCompletingADroppedTasksReminderReopensIt() throws {
    let store = try seeded([
      record("Dropped", "R1", status: .dropped), record("Still dropped", "R2", status: .dropped),
    ])
    _ = try sync(
      store,
      [
        ReminderEntry(id: "R1", listID: "L-alpha", title: "Dropped"),
        ReminderEntry(id: "R2", listID: "L-alpha", title: "Still dropped", isCompleted: true),
      ])
    let reopened = try #require(try store.task(reminderID: "R1"))
    #expect(reopened.status == .next)
    #expect(try store.task(reminderID: "R2")?.status == .dropped)
    let history = try store.history(since: .distantPast)
    #expect(history.filter { $0.kind == .reopened }.map(\.taskId) == [reopened.id])
  }

  @Test func missingReminderIsOrphanedNotDeletedAndRecovers() throws {
    let store = try seeded([record("Write report", "R1")])
    let first = try sync(store, [])
    #expect(first.orphaned.map(\.reminderID) == ["R1"])
    let row = try #require(try store.task(reminderID: "R1"))
    #expect(row.orphanedAt == now && row.deletedAt == nil)
    // Orphans stay out of the engine.
    #expect(
      try store.engineContext(now: now, calendar: .current, workHours: [], events: []).tasks
        .isEmpty)
    // A second pass does not re-flag it.
    #expect(try sync(store, []).isEmpty)

    _ = try sync(store, [ReminderEntry(id: "R1", listID: "L-alpha", title: "Write report")])
    #expect(try store.task(reminderID: "R1")?.orphanedAt == nil)

    // A closed task whose reminder is gone is not shown anywhere, so it is not flagged.
    let closed = try seeded([
      record("Filed", "R2", status: .done), record("Abandoned", "R3", status: .dropped),
    ])
    #expect(try sync(closed, []).orphaned.isEmpty)
  }

  @Test func remindersCreatedOutsideTheAppAreImportedByListRole() throws {
    let store = try seeded([])
    let result = try sync(
      store,
      [
        ReminderEntry(id: "N1", listID: "L-alpha", title: "From phone"),
        ReminderEntry(id: "N2", listID: "L-someday", title: "Learn piano"),
        ReminderEntry(id: "N3", listID: "L-waiting", title: "Invoice from Bob"),
        ReminderEntry(id: "N4", listID: "L-rituals", title: "Weekly Review"),
        ReminderEntry(id: "N5", listID: "L-unmapped", title: "Groceries"),
        ReminderEntry(id: "N6", listID: "L-alpha", title: "Done occurrence", isCompleted: true),
      ])
    #expect(result.imported.map(\.reminderID) == ["N1", "N2", "N3"])
    let n1 = try #require(try store.task(reminderID: "N1"))
    #expect(n1.status == .inbox && n1.projectId == alpha.id && n1.areaId == work.id)
    #expect(try store.task(reminderID: "N2")?.status == .someday)
    #expect(try store.task(reminderID: "N3")?.status == .waiting)
    // Imported once only.
    #expect(
      try sync(
        store,
        [
          ReminderEntry(id: "N1", listID: "L-alpha", title: "From phone"),
          ReminderEntry(id: "N2", listID: "L-someday", title: "Learn piano"),
          ReminderEntry(id: "N3", listID: "L-waiting", title: "Invoice from Bob"),
        ]
      ).isEmpty)
  }
}

extension ReconcileTests {
  @Test func onboardingImportsOrganisedListsAsNextActions() throws {
    let store = try seeded([])
    let result = try store.reconcile(
      reminders: [
        ReminderEntry(id: "A", listID: "L-alpha", title: "Spec"),
        ReminderEntry(id: "H", listID: "L-home", title: "Fix tap"),
      ],
      roles: roles, projectAreas: [alpha.id: work.id], importAsNext: ["L-home"], now: now)
    #expect(result.imported.map(\.status) == [.inbox, .next])
  }

  /// A sync that was already running can import a mapped list before onboarding's own pass runs.
  /// Onboarding's pass must still turn those items into next actions, or the board stays empty.
  @Test func onboardingTurnsItemsAlreadyImportedToTheInboxIntoNextActions() throws {
    let store = try seeded([])
    let reminders = [
      ReminderEntry(id: "A", listID: "L-alpha", title: "Spec"),
      ReminderEntry(id: "H", listID: "L-home", title: "Fix tap"),
    ]
    _ = try sync(store, reminders)
    #expect(try store.tasks().map(\.status) == [.inbox, .inbox])
    let result = try store.reconcile(
      reminders: reminders, roles: roles, projectAreas: [alpha.id: work.id],
      importAsNext: ["L-alpha"], now: now)
    try store.apply(result, at: now)
    let tasks = try store.tasks()
    #expect(tasks.first { $0.reminderID == "A" }?.status == .next)
    #expect(tasks.first { $0.reminderID == "A" }?.projectId == alpha.id)
    #expect(tasks.first { $0.reminderID == "H" }?.status == .inbox)
  }

  @Test func onboardingTurnsOnlyInboxItemsWithAnAreaIntoNextActions() throws {
    var loose = record("Sort photos", "I1", status: .inbox)
    (loose.areaId, loose.projectId) = (nil, nil)
    let store = try seeded([record("Learn piano", "S1", status: .someday), loose])
    let result = try store.reconcile(
      reminders: [
        ReminderEntry(id: "S1", listID: "L-alpha", title: "Learn piano"),
        ReminderEntry(id: "I1", listID: "L-alpha", title: "Sort photos"),
      ], roles: roles, projectAreas: [alpha.id: work.id], importAsNext: ["L-alpha"], now: now)
    try store.apply(result, at: now)
    // A next action needs an area, and someday stays someday.
    #expect(try store.task(reminderID: "S1")?.status == .someday)
    #expect(try store.task(reminderID: "I1")?.status == .inbox)
    // So a new reminder in a project list whose area is unknown arrives in the inbox.
    let unknownArea = try store.reconcile(
      reminders: [ReminderEntry(id: "N1", listID: "L-alpha", title: "Spec")], roles: roles,
      projectAreas: [:], importAsNext: ["L-alpha"], now: now)
    #expect(unknownArea.imported.map(\.status) == [.inbox])
  }

  @Test func restoreRemapPointsRowsAtRecreatedReminders() throws {
    let store = try seeded([record("Write report", "OLD")])
    _ = try sync(store, [])  // the reminder went missing
    try store.remapReminderIDs(["OLD": "NEW"], now: now)
    let row = try #require(try store.task(reminderID: "NEW"))
    #expect(row.title == "Write report" && row.orphanedAt == nil)
    #expect(
      try sync(store, [ReminderEntry(id: "NEW", listID: "L-alpha", title: "Write report")]).isEmpty)
  }

  @Test func appChangesMadeWhileASyncRunsWin() throws {
    let store = try seeded([record("Water the plants", "R1")])
    let result = try store.reconcile(
      reminders: [
        ReminderEntry(id: "R1", listID: "L-alpha", title: "Water the plants", isCompleted: true)
      ],
      roles: roles, projectAreas: [alpha.id: work.id], now: now)
    // Snoozed in the app after reconcile read the row and before the result is applied.
    var snoozed = try #require(try store.task(reminderID: "R1"))
    snoozed.snoozedUntil = now.addingTimeInterval(3_600)
    try store.save(snoozed, at: now.addingTimeInterval(1))
    try store.apply(result, at: now.addingTimeInterval(2))
    let row = try #require(try store.task(reminderID: "R1"))
    #expect(row.status == .next && row.snoozedUntil == now.addingTimeInterval(3_600))
    #expect(try store.history(since: .distantPast).isEmpty)
    // The next pass sees both.
    _ = try sync(
      store,
      [ReminderEntry(id: "R1", listID: "L-alpha", title: "Water the plants", isCompleted: true)])
    #expect(try store.task(reminderID: "R1")?.status == .done)
  }

  @Test func onlyTheRowChangedInTheAppWaitsAndTheRestOfThePassApplies() throws {
    let store = try seeded([record("Water the plants", "R1"), record("Call Ana", "R2")])
    let result = try store.reconcile(
      reminders: [
        ReminderEntry(id: "R1", listID: "L-alpha", title: "Water the plants", isCompleted: true),
        ReminderEntry(id: "R2", listID: "L-alpha", title: "Call Ana", isCompleted: true),
      ],
      roles: roles, projectAreas: [alpha.id: work.id], now: now)
    var snoozed = try #require(try store.task(reminderID: "R1"))
    snoozed.snoozedUntil = now.addingTimeInterval(3_600)
    try store.save(snoozed, at: now.addingTimeInterval(1))
    try store.apply(result, at: now.addingTimeInterval(2))
    #expect(try store.task(reminderID: "R1")?.status == .next)
    let ana = try #require(try store.task(reminderID: "R2"))
    #expect(ana.status == .done)
    #expect(try store.history(since: .distantPast).map(\.taskId) == [ana.id])
  }

  @Test func aMovedDateIsNotDoneWorkEvenBesideAnOpenReminderOfTheSameName() throws {
    var plants = record("Water plants", "R1")
    plants.reminderDue = now
    let store = try seeded([plants, record("Water plants", "R5", status: .done)])
    // The owner moved the date and added another reminder with the same name, completing neither.
    // An earlier one of that name, done in the app, is its own task, not a completed copy.
    let result = try sync(
      store,
      [
        ReminderEntry(
          id: "R1", listID: "L-alpha", title: "Water plants",
          due: .day(now.addingTimeInterval(86_400))),
        ReminderEntry(id: "N2", listID: "L-alpha", title: "Water plants"),
        ReminderEntry(id: "R5", listID: "L-alpha", title: "Water plants", isCompleted: true),
      ])
    #expect(!result.history.contains { $0.kind == .done })
  }

  @Test func onlyAnOpenReminderMovedToAnotherDateClaimsACompletedCopy() throws {
    let monday = now
    let tuesday = now.addingTimeInterval(86_400)
    func task(_ title: String, _ id: String, due: Date?) -> TaskRecord {
      var task = record(title, id)
      task.reminderDue = due
      return task
    }
    let store = try seeded([
      task("Same date", "R1", due: monday), task("Date set", "R2", due: nil),
      task("Date cleared", "R3", due: monday), task("One-off", "R4", due: monday),
    ])
    // Each has a completed reminder of its name that SQLite does not know, as a completed copy of
    // a routine would be; none of these reminders moved on as a routine does.
    let names = ["Same date", "Date set", "Date cleared", "One-off"]
    let copies = names.enumerated().map { index, title in
      ReminderEntry(id: "C\(index)", listID: "L-alpha", title: title, isCompleted: true)
    }
    let result = try sync(
      store,
      [
        ReminderEntry(id: "R1", listID: "L-alpha", title: "Same date", due: .time(monday)),
        ReminderEntry(id: "R2", listID: "L-alpha", title: "Date set", due: .time(tuesday)),
        ReminderEntry(id: "R3", listID: "L-alpha", title: "Date cleared"),
        // Completed in Reminders after its date was moved: done once, by its own completion.
        ReminderEntry(
          id: "R4", listID: "L-alpha", title: "One-off", isCompleted: true, due: .time(tuesday)),
      ] + copies)
    let done = result.history.filter { $0.kind == .done }
    let one = try #require(try store.task(reminderID: "R4"))
    #expect(done.map(\.taskId) == [one.id])
  }

  @Test func aRemovedOrChangedDateClearsOnlyWhatItSet() throws {
    let nine = now.addingTimeInterval(3_600)
    func task(_ title: String, _ id: String, due: Date) -> TaskRecord {
      var task = record(title, id)
      task.reminderDue = due
      return task
    }
    var call = task("Call", "R1", due: nine)
    call.time = nine
    var pay = task("Pay", "R2", due: nine)
    pay.time = nine.addingTimeInterval(1_800)  // moved in the app
    // Read under the old rule, which set a deadline at the end of the day.
    let thursday = now.addingTimeInterval(86_400 * 3)
    var renew = task("Renew", "R3", due: thursday.addingTimeInterval(86_399))
    renew.deadline = renew.reminderDue
    let store = try seeded([call, pay, renew])
    let friday = now.addingTimeInterval(86_400 * 4)
    _ = try sync(
      store,
      [
        ReminderEntry(id: "R1", listID: "L-alpha", title: "Call"),
        ReminderEntry(id: "R2", listID: "L-alpha", title: "Pay"),
        ReminderEntry(id: "R3", listID: "L-alpha", title: "Renew", due: .day(friday)),
      ])
    #expect(try store.task(reminderID: "R1")?.time == nil)
    #expect(try store.task(reminderID: "R2")?.time == nine.addingTimeInterval(1_800))
    let renewed = try #require(try store.task(reminderID: "R3"))
    #expect(renewed.deadline == nil && renewed.deferUntil == friday)
  }

  @Test func aRoutineCompletedInRemindersRecordsItsOwnCompletedCopy() throws {
    let monday = now
    let tuesday = now.addingTimeInterval(86_400)
    var water = record("Water", "W1")
    water.reminderDue = monday.addingTimeInterval(9 * 3_600)
    // Seen under the old rule: the end of Monday.
    var bins = record("Bins", "B1")
    bins.reminderDue = monday.addingTimeInterval(86_399)
    let store = try seeded([water, bins])
    let waterDone = monday.addingTimeInterval(10 * 3_600)
    let binsDone = monday.addingTimeInterval(11 * 3_600)
    let result = try sync(
      store,
      [
        // Another completed reminder, not a copy of either routine.
        ReminderEntry(id: "M1", listID: "L-alpha", title: "Buy milk", isCompleted: true),
        ReminderEntry(
          id: "W1", listID: "L-alpha", title: "Water",
          due: .time(tuesday.addingTimeInterval(9 * 3_600))),
        ReminderEntry(
          id: "W2", listID: "L-alpha", title: "Water", isCompleted: true, completionDate: waterDone,
          due: .time(monday.addingTimeInterval(9 * 3_600))),
        ReminderEntry(id: "B1", listID: "L-alpha", title: "Bins", due: .day(tuesday)),
        ReminderEntry(
          id: "B2", listID: "L-alpha", title: "Bins", isCompleted: true, completionDate: binsDone,
          due: .day(monday)),
      ])
    let done = result.history.filter { $0.kind == .done }
    #expect(done.map(\.at) == [waterDone, binsDone])
  }

  @Test func aCompletedCopyWithNoDueDateCountsForTheRoutine() throws {
    var water = record("Water", "W1")
    water.reminderDue = now
    let store = try seeded([water])
    let doneAt = now.addingTimeInterval(3_600)
    let result = try sync(
      store,
      [
        ReminderEntry(
          id: "W1", listID: "L-alpha", title: "Water", due: .time(now.addingTimeInterval(86_400))),
        ReminderEntry(
          id: "W2", listID: "L-alpha", title: "Water", isCompleted: true, completionDate: doneAt),
      ])
    #expect(result.history.filter { $0.kind == .done }.map(\.at) == [doneAt])
  }

  @Test func anOldOneOffWithNoDueDateIsNotTakenForTheRoutinesCopy() throws {
    var water = record("Water", "W1")
    water.reminderDue = now
    let store = try seeded([water])
    let doneAt = now.addingTimeInterval(1_800)
    let result = try sync(
      store,
      [
        ReminderEntry(
          id: "W1", listID: "L-alpha", title: "Water", due: .time(now.addingTimeInterval(86_400))),
        // A one-off with the same title, completed long before the routine existed.
        ReminderEntry(
          id: "W0", listID: "L-alpha", title: "Water", isCompleted: true,
          completionDate: now.addingTimeInterval(-86_400 * 300)),
        ReminderEntry(
          id: "W2", listID: "L-alpha", title: "Water", isCompleted: true, completionDate: doneAt,
          due: .time(now)),
      ])
    #expect(result.history.filter { $0.kind == .done }.map(\.at) == [doneAt])

    // With no copy due on that date, the old one-off still does not count.
    var bins = record("Bins", "B1")
    bins.reminderDue = now
    let other = try seeded([bins])
    let none = try sync(
      other,
      [
        ReminderEntry(
          id: "B1", listID: "L-alpha", title: "Bins", due: .time(now.addingTimeInterval(86_400))),
        ReminderEntry(
          id: "B0", listID: "L-alpha", title: "Bins", isCompleted: true,
          completionDate: now.addingTimeInterval(-86_400 * 300)),
      ])
    #expect(none.history.filter { $0.kind == .done }.isEmpty)
  }

  @Test func aCopyDueOnTheOldDateCountsOnlyWhenItsReminderMovedOnUncompleted() throws {
    let monday = now
    let tuesday = now.addingTimeInterval(86_400)
    func task(_ title: String, _ id: String) -> TaskRecord {
      var task = record(title, id)
      task.reminderDue = monday
      return task
    }
    let store = try seeded([
      task("Same date", "R1"), task("Date cleared", "R2"), task("One-off", "R3"),
    ])
    // Each has a completed reminder of its name due on Monday that SQLite does not know, as the
    // completed copy of a routine would be; none of these reminders moved on as a routine does.
    let copies = ["Same date", "Date cleared", "One-off"].enumerated().map { index, title in
      ReminderEntry(
        id: "C\(index)", listID: "L-alpha", title: title, isCompleted: true,
        completionDate: monday, due: .time(monday))
    }
    let result = try sync(
      store,
      [
        ReminderEntry(id: "R1", listID: "L-alpha", title: "Same date", due: .time(monday)),
        ReminderEntry(id: "R2", listID: "L-alpha", title: "Date cleared"),
        // Moved, then completed in Reminders: done once, by its own completion.
        ReminderEntry(
          id: "R3", listID: "L-alpha", title: "One-off", isCompleted: true,
          completionDate: tuesday, due: .time(tuesday)),
      ] + copies)
    let oneOff = try #require(try store.task(reminderID: "R3"))
    #expect(result.history.filter { $0.kind == .done }.map(\.taskId) == [oneOff.id])
  }

  @Test func onlyACompletedReminderSQLiteDoesNotKnowIsARoutinesCopy() throws {
    let monday = now
    var water = record("Water", "W1")
    water.reminderDue = monday
    // An earlier task of the same name, done in the app and completed in Reminders.
    var earlier = record("Water", "K1", status: .done)
    earlier.reminderDue = monday
    let store = try seeded([water, earlier])
    let result = try sync(
      store,
      [
        ReminderEntry(
          id: "W1", listID: "L-alpha", title: "Water",
          due: .time(monday.addingTimeInterval(86_400))),
        // Due on the routine's old date, yet not its completed copy: open, known, another title,
        // another list, or due on a third date.
        ReminderEntry(id: "N1", listID: "L-alpha", title: "Water", due: .time(monday)),
        ReminderEntry(
          id: "K1", listID: "L-alpha", title: "Water", isCompleted: true, completionDate: monday,
          due: .time(monday)),
        ReminderEntry(
          id: "C1", listID: "L-alpha", title: "Water the garden", isCompleted: true,
          completionDate: monday, due: .time(monday)),
        ReminderEntry(
          id: "C2", listID: "L-home", title: "Water", isCompleted: true, completionDate: monday,
          due: .time(monday)),
        ReminderEntry(
          id: "C3", listID: "L-alpha", title: "Water", isCompleted: true, completionDate: monday,
          due: .time(monday.addingTimeInterval(-86_400))),
      ])
    #expect(!result.history.contains { $0.kind == .done })
  }

  @Test func aCopyWithNoDueDateCompletedAsTheAppSavedTheTaskCounts() throws {
    var water = record("Water", "W1")
    water.reminderDue = now
    let store = try seeded([water])
    #expect(try store.task(reminderID: "W1")?.updatedAt == now)
    let result = try sync(
      store,
      [
        ReminderEntry(
          id: "W1", listID: "L-alpha", title: "Water", due: .time(now.addingTimeInterval(86_400))),
        ReminderEntry(
          id: "W2", listID: "L-alpha", title: "Water", isCompleted: true, completionDate: now),
      ])
    #expect(result.history.filter { $0.kind == .done }.map(\.at) == [now])
  }

  /// Un-completing a reminder in Reminders is a reopen that cancels its done, whether or not its
  /// date changed; only a dropped routine that Reminders moved to its next date is no reopen.
  @Test func unCompletingAReminderIsAReopenUnlessARoutineMovedOn() throws {
    let monday = now
    let tuesday = now.addingTimeInterval(86_400)
    func task(_ title: String, _ id: String, due: Date?, status: TaskItem.Status) -> TaskRecord {
      var task = record(title, id, status: status)
      task.reminderDue = due
      return task
    }
    let store = try seeded([
      task("Date added", "R1", due: nil, status: .done),
      task("Same date", "R2", due: monday, status: .done),
      task("Date cleared", "R3", due: monday, status: .done),
      task("Skipped routine", "R4", due: monday, status: .dropped),
    ])
    let result = try sync(
      store,
      [
        ReminderEntry(id: "R1", listID: "L-alpha", title: "Date added", due: .time(tuesday)),
        ReminderEntry(id: "R2", listID: "L-alpha", title: "Same date", due: .time(monday)),
        ReminderEntry(id: "R3", listID: "L-alpha", title: "Date cleared"),
        ReminderEntry(id: "R4", listID: "L-alpha", title: "Skipped routine", due: .time(tuesday)),
      ])
    #expect(Set(result.reopened.map(\.reminderID)) == ["R1", "R2", "R3", "R4"])
    let reopenedIDs = try ["R1", "R2", "R3"].map { try #require(try store.task(reminderID: $0)).id }
    #expect(
      Set(result.history.filter { $0.kind == .reopened }.map(\.taskId)) == Set(reopenedIDs))
    #expect(result.history.filter { $0.kind == .reopened }.count == 3)
  }

  @Test func completionDatesAtTheEdgeOfTheTasksLifeAreKept() throws {
    // The task was created at `now`; Reminders may be up to two days off either way.
    let store = try seeded([record("Early", "R1"), record("Late", "R2")])
    let early = now - Store.completionSkew
    let late = now + Store.completionSkew
    let result = try sync(
      store,
      [
        ReminderEntry(
          id: "R1", listID: "L-alpha", title: "Early", isCompleted: true, completionDate: early),
        ReminderEntry(
          id: "R2", listID: "L-alpha", title: "Late", isCompleted: true, completionDate: late),
      ])
    let done = result.history.filter { $0.kind == .done }
    #expect(Set(done.map(\.at)) == [early, late])
    #expect(done.allSatisfy { $0.timeUnknown != true })
  }

  @Test func completionDatesOutsideTheTasksLifeTakeTheSyncsTime() throws {
    var water = record("Water", "W1")
    water.reminderDue = now
    let store = try seeded([record("Write report", "R1"), water])
    let ancient = Date(timeIntervalSince1970: -2_208_988_800)  // 1 January 1900
    let result = try sync(
      store,
      [
        ReminderEntry(
          id: "R1", listID: "L-alpha", title: "Write report", isCompleted: true,
          completionDate: ancient),
        ReminderEntry(
          id: "W1", listID: "L-alpha", title: "Water", due: .time(now.addingTimeInterval(86_400))),
        ReminderEntry(
          id: "W2", listID: "L-alpha", title: "Water", isCompleted: true,
          completionDate: now.addingTimeInterval(86_400 * 365 * 50), due: .time(now)),
      ])
    let done = try store.history(since: .distantPast).filter { $0.kind == .done }
    #expect(done.count == 2)
    #expect(done.allSatisfy { $0.at == now && $0.timeUnknown == true })
    #expect(try store.lastWorked()[alpha.id] == now)
  }

  @Test func aResultWithAnyChangeIsNotEmpty() {
    #expect(ReconcileResult().isEmpty)
    var updated = ReconcileResult()
    updated.updated = [record("Write report", "R1")]
    var imported = ReconcileResult()
    imported.imported = [record("Pay rent", "N1")]
    var history = ReconcileResult()
    history.history = [HistoryRecord(taskId: UUID(), projectId: nil, kind: .done, at: now)]
    #expect(!updated.isEmpty && !imported.isEmpty && !history.isEmpty)
  }

  @Test func dueDatesSetInRemindersReachTasksWithoutUndoingAppEdits() throws {
    let appDeadline = now.addingTimeInterval(86_400 * 3)
    var appointment = record("Dentist", "R1")
    appointment.timedKind = .appointment
    var planned = record("Budget", "R2")
    planned.deadline = appDeadline  // set in task-priority, never written to Reminders
    // Read under the old rule, when a date without a time became a deadline at the end of the day.
    var legacy = record("Renew passport", "R3")
    let legacyDue = now.addingTimeInterval(86_400 * 4 - 1)
    (legacy.deadline, legacy.reminderDue) = (legacyDue, legacyDue)
    // Also read under the old rule, then given a Not before in the app.
    var legacyPlanned = record("Book the ITV", "R4")
    let legacyPlannedDue = now.addingTimeInterval(86_400 * 2 - 1)
    (legacyPlanned.deadline, legacyPlanned.reminderDue) = (legacyPlannedDue, legacyPlannedDue)
    legacyPlanned.deferUntil = now.addingTimeInterval(86_400 * 5)
    let store = try seeded([appointment, planned, legacy, legacyPlanned])
    let nine = now.addingTimeInterval(3_600)
    let friday = now.addingTimeInterval(86_400 * 2)
    let thursday = now.addingTimeInterval(86_400 * 3)

    _ = try sync(
      store,
      [
        ReminderEntry(id: "R1", listID: "L-alpha", title: "Dentist", due: .time(nine)),
        ReminderEntry(id: "R2", listID: "L-alpha", title: "Budget", due: .day(friday)),
        ReminderEntry(id: "R3", listID: "L-alpha", title: "Renew passport", due: .day(thursday)),
        ReminderEntry(
          id: "R4", listID: "L-alpha", title: "Book the ITV",
          due: .day(now.addingTimeInterval(86_400))),
        ReminderEntry(id: "N1", listID: "L-home", title: "Pay rent", due: .day(friday)),
      ])
    // Same date in the new format: the app's Not before stays, the old rule's deadline goes.
    let itv = try #require(try store.task(reminderID: "R4"))
    #expect(itv.deferUntil == now.addingTimeInterval(86_400 * 5) && itv.deadline == nil)
    var dentist = try #require(try store.task(reminderID: "R1"))
    #expect(dentist.time == nine && dentist.timedKind == .appointment)
    // A date without a time means "not before", and sits beside a deadline set in the app.
    let budget = try #require(try store.task(reminderID: "R2"))
    #expect(budget.deferUntil == friday && budget.deadline == appDeadline)
    let passport = try #require(try store.task(reminderID: "R3"))
    #expect(passport.deferUntil == thursday && passport.deadline == nil)
    let rent = try #require(try store.task(reminderID: "N1"))
    #expect(rent.deferUntil == friday && rent.deadline == nil)

    // Moved in task-priority: the unchanged Reminders dates must not move them back.
    dentist.time = nine.addingTimeInterval(1_800)
    try store.save(dentist, at: now)
    var movedRent = rent
    movedRent.deferUntil = thursday
    try store.save(movedRent, at: now)
    let unchanged = [
      ReminderEntry(id: "R1", listID: "L-alpha", title: "Dentist", due: .time(nine)),
      ReminderEntry(id: "R2", listID: "L-alpha", title: "Budget", due: .day(friday)),
      ReminderEntry(id: "R3", listID: "L-alpha", title: "Renew passport", due: .day(thursday)),
      ReminderEntry(
        id: "R4", listID: "L-alpha", title: "Book the ITV",
        due: .day(now.addingTimeInterval(86_400))),
      ReminderEntry(id: "N1", listID: "L-home", title: "Pay rent", due: .day(friday)),
    ]
    #expect(try sync(store, unchanged).isEmpty)
    #expect(try store.task(reminderID: "R1")?.time == nine.addingTimeInterval(1_800))
    #expect(try store.task(reminderID: "N1")?.deferUntil == thursday)

    // Date removed in Reminders: the Not before it set goes, the app's deadline stays.
    _ = try sync(
      store,
      [
        ReminderEntry(id: "R1", listID: "L-alpha", title: "Dentist", due: .time(nine)),
        ReminderEntry(id: "R2", listID: "L-alpha", title: "Budget"),
        ReminderEntry(id: "R3", listID: "L-alpha", title: "Renew passport", due: .day(thursday)),
        ReminderEntry(id: "N1", listID: "L-home", title: "Pay rent"),
      ])
    let cleared = try #require(try store.task(reminderID: "R2"))
    #expect(cleared.deferUntil == nil && cleared.deadline == appDeadline)
    #expect(try store.task(reminderID: "N1")?.deferUntil == thursday)
  }
}
