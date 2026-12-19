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

  @Test func editsMovesAndCompletionInRemindersReachSQLite() throws {
    let store = try seeded([
      record("Write report", "R1"), record("Call Ana", "R2"), record("Old", "R3", status: .done),
    ])
    let completedAt = now.addingTimeInterval(-60)
    _ = try sync(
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
