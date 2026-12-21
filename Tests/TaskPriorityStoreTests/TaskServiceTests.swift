import Foundation
import TaskPriorityCore
import Testing

@testable import TaskPriorityStore

/// Reminders in memory. Has no delete, like the real writer.
final class FakeReminders: ReminderWriter, @unchecked Sendable {
  struct Item: Equatable {
    var title: String
    var notes: String
    var listID: String
    var completed = false
  }
  var items: [String: Item] = [:]
  var lists: [String: String] = [:]
  /// Calls to `updateReminder`; each one saves the reminder in the real writer.
  var updates = 0
  private var next = 0

  func createReminder(title: String, notes: String, listID: String) throws -> String {
    next += 1
    items["R\(next)"] = Item(title: title, notes: notes, listID: listID)
    return "R\(next)"
  }
  func updateReminder(id: String, title: String?, notes: String?, listID: String?) throws {
    updates += 1
    if let title { items[id]!.title = title }
    if let notes { items[id]!.notes = notes }
    if let listID { items[id]!.listID = listID }
  }
  /// Runs after each completion change, like the change notification that starts a sync.
  var onSetCompleted: (() -> Void)?
  func setCompleted(id: String, _ completed: Bool) throws {
    items[id]!.completed = completed
    onSetCompleted?()
  }
  func stopRepeating(id: String) throws {}
  func createList(title: String) throws -> String {
    next += 1
    lists["L\(next)"] = title
    return "L\(next)"
  }
}

/// Starts a sync pass on another thread whenever a reminder is created, as the app's change
/// observer does, and gives it a moment to run before the create returns.
final class SyncingReminders: ReminderWriter, @unchecked Sendable {
  let base: FakeReminders
  let sync: @Sendable (String, String, String) throws -> Void
  private let done = DispatchSemaphore(value: 0)
  private let lock = NSLock()
  private var pending = 0
  private var failure: (any Error)?

  init(_ base: FakeReminders, sync: @escaping @Sendable (String, String, String) throws -> Void) {
    self.base = base
    self.sync = sync
  }

  func createReminder(title: String, notes: String, listID: String) throws -> String {
    let id = try base.createReminder(title: title, notes: notes, listID: listID)
    lock.withLock { pending += 1 }
    let (sync, done, lock) = (sync, done, lock)
    Thread {
      do { try sync(id, title, listID) } catch { lock.withLock { self.failure = error } }
      done.signal()
    }.start()
    // Long enough for an unblocked pass to finish before the caller saves.
    if done.wait(timeout: .now() + 0.5) == .success { lock.withLock { pending -= 1 } }
    return id
  }
  /// Waits for passes still running and rethrows the first failure.
  func finish() throws {
    while lock.withLock({ pending }) > 0 {
      done.wait()
      lock.withLock { pending -= 1 }
    }
    if let failure = lock.withLock({ failure }) { throw failure }
  }
  func updateReminder(id: String, title: String?, notes: String?, listID: String?) throws {
    try base.updateReminder(id: id, title: title, notes: notes, listID: listID)
  }
  func setCompleted(id: String, _ completed: Bool) throws {
    try base.setCompleted(id: id, completed)
  }
  func stopRepeating(id: String) throws {}
  func createList(title: String) throws -> String { try base.createList(title: title) }
}

@Suite struct TaskServiceTests {
  let now = Date(timeIntervalSince1970: 1_797_000_000)
  let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }()
  let work = Area(name: "Work", kind: .work, weeklyHours: 40)
  let alpha: Project
  let reminders = FakeReminders()
  let service: TaskService

  init() throws {
    alpha = Project(name: "Alpha", areaID: work.id, share: 0.5)
    let store = try Store.inMemory()
    try store.save(AreaRecord(work, at: now), at: now)
    try store.save(ProjectRecord(alpha, at: now), at: now)
    service = TaskService(store: store, reminders: reminders)
  }

  @Test func captureStaysInSQLiteUntilClarified() throws {
    let items = try service.capture("Draft spec #alpha\nCall Ana", calendar: calendar, now: now)
    #expect(items.map(\.title) == ["Draft spec", "Call Ana"])
    #expect(items.allSatisfy { $0.status == .inbox && $0.reminderID == nil })
    #expect(items[0].projectId == alpha.id)
    #expect(reminders.items.isEmpty)
    let captured = try service.store.history(since: now).filter { $0.kind == .captured }
    #expect(captured.map(\.taskId) == items.map(\.id))
    #expect(captured.first?.projectId == alpha.id)
  }

  @Test func clarifyCreatesTheReminderInTheProjectListOnce() throws {
    let item = try service.capture("draft spec", calendar: calendar, now: now)[0]
    let answer = Clarification(
      title: "Draft the spec outline", outcome: .next, projectID: alpha.id,
      estimate: EstimateRange(min: 30, likely: 60, max: 120))
    let clarified = try service.clarify(item.id, answer, now: now)
    #expect(clarified.status == .next && clarified.areaId == work.id)
    let reminderID = try #require(clarified.reminderID)
    let listID = reminders.items[reminderID]!.listID
    #expect(reminders.lists[listID] == "Alpha · Tsunneko")
    #expect(try service.store.appLists().map(\.listID) == [listID])

    // Re-clarifying updates the same reminder instead of adding one.
    _ = try service.clarify(item.id, answer, now: now)
    #expect(reminders.items.count == 1)
  }

  @Test func waitingForCarriesTheProjectInNotes() throws {
    let item = try service.capture("invoice from Bob", calendar: calendar, now: now)[0]
    let clarified = try service.clarify(
      item.id,
      Clarification(
        title: "Invoice from Bob", outcome: .waiting(who: "Bob", followUp: nil),
        projectID: alpha.id), now: now)
    let reminder = reminders.items[clarified.reminderID!]!
    #expect(reminders.lists[reminder.listID] == "Waiting For · Tsunneko")
    #expect(reminder.notes == "Project: Alpha")
    #expect(clarified.waitingFor == "Bob")
  }

  @Test func waitingInAProjectKeepsTheOwnersNotes() throws {
    var item = try service.capture("contract from Ana", calendar: calendar, now: now)[0]
    item.notes = "Door code 4821"
    try service.store.save(item, at: now)
    let answer = Clarification(
      title: "Contract from Ana", outcome: .waiting(who: "Ana", followUp: nil),
      projectID: alpha.id)
    let clarified = try service.clarify(item.id, answer, now: now)
    #expect(clarified.notes == "Door code 4821\nProject: Alpha")
    #expect(try service.store.task(id: item.id)?.notes == "Door code 4821\nProject: Alpha")
    #expect(reminders.items[clarified.reminderID!]!.notes == "Door code 4821\nProject: Alpha")
    // Clarifying again does not add the line twice.
    let again = try service.clarify(item.id, answer, now: now)
    #expect(again.notes == "Door code 4821\nProject: Alpha")
  }

  /// A sync pass that starts while clarify writes the new reminder waits for clarify's save,
  /// so it sees the reminder as known instead of importing it as a second task.
  @Test func syncDuringClarifyDoesNotImportTheNewReminder() throws {
    let store = service.store
    let syncing = SyncingReminders(reminders) { id, title, listID in
      let roles = Dictionary(
        uniqueKeysWithValues: try store.appLists().map { ($0.listID, $0.role) })
      let result = try store.reconcile(
        reminders: [ReminderEntry(id: id, listID: listID, title: title)], roles: roles,
        projectAreas: [alpha.id: work.id], now: now)
      try store.apply(result, at: now)
    }
    let racing = TaskService(store: store, reminders: syncing)
    let item = try racing.capture("Draft spec", calendar: calendar, now: now)[0]
    let clarified = try racing.clarify(
      item.id, Clarification(title: "Draft spec", outcome: .next, projectID: alpha.id), now: now)
    try syncing.finish()
    #expect(try store.tasks().map(\.id) == [item.id])
    #expect(try store.task(id: item.id)?.reminderID == clarified.reminderID)
  }

  @Test func aReminderInTheOwnersListIsNotWrittenWhenOnlyTheStatusChanges() throws {
    var record = TaskRecord(inbox: "Imported", at: now)
    record.status = .next
    record.areaId = work.id
    record.reminderID = try reminders.createReminder(title: "Imported", notes: "", listID: "Mine")
    record.listID = "Mine"
    try service.store.save(record, at: now)
    for status in [TaskItem.Status.waiting, .someday, .next] {
      try service.setStatus(record.id, status, now: now)
    }
    #expect(reminders.updates == 0)
    #expect(reminders.items[record.reminderID!]?.listID == "Mine")
  }

  @Test func eachKindAndOwnerGetsItsOwnList() throws {
    let beta = Project(name: "Beta", areaID: work.id, share: 0.5)
    try service.store.save(ProjectRecord(beta, at: now), at: now)
    let answers = [
      Clarification(title: "Ask Bob", outcome: .waiting(who: "Bob", followUp: nil)),
      Clarification(title: "Learn piano", outcome: .someday),
      Clarification(title: "Spec", outcome: .next, projectID: alpha.id),
      Clarification(title: "Launch", outcome: .next, projectID: beta.id),
      Clarification(title: "Expenses", outcome: .next, areaID: work.id),
    ]
    var lists: [String] = []
    for answer in answers {
      let item = try service.capture(answer.title, calendar: calendar, now: now)[0]
      lists.append(try service.clarify(item.id, answer, now: now).listID!)
    }
    #expect(
      lists.map { reminders.lists[$0] } == [
        "Waiting For · Tsunneko", "Someday / Maybe · Tsunneko", "Alpha · Tsunneko",
        "Beta · Tsunneko", "Work · Tsunneko",
      ])
  }

  @Test func nextActionWithoutAreaIsRefused() throws {
    let item = try service.capture("something", calendar: calendar, now: now)[0]
    #expect(throws: TaskServiceError.needsArea) {
      try service.clarify(item.id, Clarification(title: "Something", outcome: .next), now: now)
    }
    #expect(reminders.items.isEmpty)
  }

  @Test func anImportedReminderStillNeedsAnAreaToBecomeANextAction() throws {
    // It already has a reminder, so no list has to be chosen for it: only the area check refuses.
    var record = TaskRecord(inbox: "Imported", at: now)
    record.reminderID = try reminders.createReminder(title: "Imported", notes: "", listID: "Mine")
    try service.store.save(record, at: now)
    #expect(throws: TaskServiceError.needsArea) {
      try service.clarify(record.id, Clarification(title: "Renamed", outcome: .done), now: now)
    }
    let after = try #require(try service.store.task(id: record.id))
    #expect(after.status == .inbox && after.title == "Imported")
  }

  @Test func dropCompletesTheReminderAndKeepsTheRow() throws {
    let item = try service.capture("old idea", calendar: calendar, now: now)[0]
    let dropped = try service.clarify(
      item.id, Clarification(title: "Old idea", outcome: .drop, areaID: work.id), now: now)
    #expect(dropped.status == .dropped && dropped.deletedAt == nil)
    #expect(reminders.items[dropped.reminderID!]!.completed)
    // Back to next: un-completed, in the area's own list.
    let revived = try service.setStatus(item.id, .next, now: now)
    let reminder = reminders.items[revived.reminderID!]!
    #expect(!reminder.completed && reminders.lists[reminder.listID] == "Work · Tsunneko")
  }

  @Test(arguments: [false, true])
  func staleSyncDoesNotCountAnExternalDoneAtTheSameTimestamp(drop: Bool) throws {
    let item = try service.capture("Review", calendar: calendar, now: now)[0]
    let task = try service.clarify(
      item.id, Clarification(title: "Review", outcome: .next, areaID: work.id), now: now)
    let store = service.store
    // The notification saw a completed reminder while SQLite still had the open task.
    let entry = ReminderEntry(
      id: try #require(task.reminderID), listID: try #require(task.listID), title: task.title,
      isCompleted: true)
    let pending = try store.reconcile(reminders: [entry], roles: [:], projectAreas: [:], now: now)
    #expect(pending.history.map(\.detail) == ["completed in Reminders"])
    if drop {
      try service.from(.now).setStatus(task.id, .dropped, now: now)
    } else {
      try service.from(.now).complete(task.id, now: now)
    }
    try store.apply(pending, at: now)
    let actions = try store.history(since: now).filter { $0.kind == .done || $0.kind == .dropped }
    #expect(actions.map(\.kind) == [drop ? .dropped : .done])
    #expect(actions.map(\.actionSource) == [.now])
    #expect(try store.task(id: task.id)?.status == (drop ? .dropped : .done))
  }

  @Test func closingAClosedTaskAgainLogsNothingAndReopeningUncompletesIt() throws {
    for status in [TaskItem.Status.done, .dropped] {
      let item = try service.capture("Close me", calendar: calendar, now: now)[0]
      _ = try service.clarify(
        item.id, Clarification(title: "Close me", outcome: .next, areaID: work.id), now: now)
      try service.setStatus(item.id, status, now: now)
      let logged = try service.store.history(since: now).filter { $0.taskId == item.id }.count
      try service.setStatus(item.id, status, now: now.addingTimeInterval(60))
      #expect(try service.store.history(since: now).filter { $0.taskId == item.id }.count == logged)
      // Moving between Done and Drop is not a reopen.
      let other: TaskItem.Status = status == .done ? .dropped : .done
      try service.setStatus(item.id, other, now: now.addingTimeInterval(90))
      #expect(
        try service.store.history(since: now).last { $0.taskId == item.id }?.kind
          == (other == .dropped ? .dropped : .statusChanged))
      // Reopening un-completes the reminder.
      let reopened = try service.setStatus(item.id, .next, now: now.addingTimeInterval(120))
      #expect(reminders.items[reopened.reminderID!]?.completed == false)
    }
  }

  @Test func reopeningToSomedayOrWaitingSurvivesTheNextSync() throws {
    for (closed, open) in [(TaskItem.Status.done, TaskItem.Status.someday), (.dropped, .waiting)] {
      let item = try service.capture("Reopen me", calendar: calendar, now: now)[0]
      _ = try service.clarify(
        item.id, Clarification(title: "Reopen me", outcome: .next, areaID: work.id), now: now)
      try service.setStatus(item.id, closed, now: now)
      let reopened = try service.setStatus(item.id, open, now: now.addingTimeInterval(60))
      let reminderID = try #require(reopened.reminderID)
      let reminder = try #require(reminders.items[reminderID])
      #expect(!reminder.completed)
      // Reminders as the next sync reads them.
      let store = service.store
      let later = now.addingTimeInterval(120)
      let doneBefore = try store.history(since: now).filter {
        $0.taskId == item.id && $0.kind == .done
      }.count
      let result = try store.reconcile(
        reminders: [
          ReminderEntry(
            id: reminderID, listID: reminder.listID, title: reminder.title,
            isCompleted: reminder.completed, completionDate: reminder.completed ? later : nil)
        ], roles: [:], projectAreas: [:], now: later)
      try store.apply(result, at: later)
      #expect(try store.task(id: item.id)?.status == open)
      #expect(
        try store.history(since: now).filter { $0.taskId == item.id && $0.kind == .done }.count
          == doneBefore)
    }
  }

  @Test func settingTheStatusATaskAlreadyHasChangesNothing() throws {
    for status in [TaskItem.Status.next, .waiting, .someday, .inbox] {
      let item = try service.capture("Keep me", calendar: calendar, now: now)[0]
      _ = try service.clarify(
        item.id, Clarification(title: "Keep me", outcome: .next, areaID: work.id), now: now)
      try service.setStatus(item.id, status, now: now)
      let before = try #require(try service.store.task(id: item.id))
      let logged = try service.store.history(since: now).filter { $0.taskId == item.id }.count
      try service.setStatus(item.id, status, now: now.addingTimeInterval(60))
      #expect(try service.store.history(since: now).filter { $0.taskId == item.id }.count == logged)
      #expect(try service.store.task(id: item.id)?.updatedAt == before.updatedAt)
    }
  }

  @Test func swappingToAProjectPicksItsFirstTaskThatCanBeDoneNow() throws {
    // Ranked first but deferred to tomorrow: not one to swap to.
    let later = TaskItem(
      title: "Later", areaID: work.id, projectID: alpha.id, createdAt: now,
      deferUntil: now.addingTimeInterval(86_400), planRank: 0)
    let ready = TaskItem(
      title: "Ready", areaID: work.id, projectID: alpha.id, createdAt: now, planRank: 1)
    for item in [later, ready] { try service.store.save(TaskRecord(item, at: now), at: now) }
    let context = EngineContext(
      now: now, calendar: calendar, areas: [work], projects: [alpha], tasks: [later, ready])
    #expect(try service.swap(to: alpha.id, context: context)?.id == ready.id)
  }

  @Test func aSyncStartedByDoneDoesNotCountItTwice() throws {
    let item = try service.capture("Review", calendar: calendar, now: now)[0]
    let task = try service.clarify(
      item.id, Clarification(title: "Review", outcome: .next, areaID: work.id), now: now)
    let (store, now) = (service.store, now)
    let entry = ReminderEntry(
      id: try #require(task.reminderID), listID: try #require(task.listID), title: task.title,
      isCompleted: true)
    // Reminders has the completion, and the sync it starts runs on its own thread. Given the
    // chance, it finishes before Done saves.
    let sync = DispatchGroup()
    reminders.onSetCompleted = {
      sync.enter()
      Thread.detachNewThread {
        if let result = try? store.reconcile(
          reminders: [entry], roles: [:], projectAreas: [:], now: now)
        {
          try? store.apply(result, at: now)
        }
        sync.leave()
      }
      _ = sync.wait(timeout: .now() + 0.5)
    }
    try service.from(.now).complete(task.id, now: now)
    sync.wait()
    let done = try store.history(since: now).filter { $0.kind == .done }
    #expect(done.map(\.actionSource) == [.now])
    #expect(try store.task(id: task.id)?.status == .done)
  }

  @Test func completeAndSnoozeFeedHistoryAndTheEngine() throws {
    let item = try service.capture("draft spec", calendar: calendar, now: now)[0]
    _ = try service.clarify(
      item.id,
      Clarification(
        title: "Draft spec", outcome: .next, projectID: alpha.id,
        estimate: EstimateRange(min: 20, likely: 40, max: 90)), now: now)
    let later = now.addingTimeInterval(3600)
    let snoozed = try service.snooze(item.id, until: later, resumeNote: "section 2", now: now)
    #expect(snoozed.snoozedUntil == later && snoozed.resumeNote == "section 2")
    let context = try service.store.engineContext(
      now: now, calendar: calendar, workHours: [], events: [])
    #expect(context.nowView().decision == .nothing)

    let done = try service.complete(item.id, now: later)
    #expect(done.status == .done && reminders.items[done.reminderID!]!.completed)
    #expect(try service.store.minutesWorked(since: now) == [alpha.id: 40])
    #expect(try service.store.lastWorked() == [alpha.id: later])
  }
}

extension TaskServiceTests {
  /// Plan section 6: the owner's lists are never written to or emptied by the app.
  @Test func newRemindersGoToAppListsAndTheOwnersListsKeepTheirs() throws {
    // Alpha is mapped to the owner's own list, which already holds an imported reminder.
    var project = try #require(try service.store.projects().first)
    project.reminderListID = "L-owner"
    try service.store.save(project, at: now)
    reminders.items["R-owner"] = .init(title: "Old task", notes: "", listID: "L-owner")
    var imported = TaskRecord(inbox: "Old task", reminderID: "R-owner", at: now)
    imported.listID = "L-owner"
    try service.store.save(imported, at: now)

    let item = try service.capture("new task #alpha", calendar: calendar, now: now)[0]
    let created = try service.clarify(
      item.id, Clarification(title: "New task", outcome: .next, projectID: alpha.id), now: now)
    let appList = try #require(reminders.items[created.reminderID!]?.listID)
    #expect(appList != "L-owner" && reminders.lists[appList] == "Alpha · Tsunneko")

    // Clarifying the imported reminder edits it but leaves it in the owner's list, and changing
    // its status keeps it there too.
    _ = try service.clarify(
      imported.id, Clarification(title: "Old task, clarified", outcome: .next, projectID: alpha.id),
      now: now)
    _ = try service.setStatus(imported.id, .someday, now: now)
    #expect(
      reminders.items["R-owner"]
        == .init(title: "Old task, clarified", notes: "", listID: "L-owner"))
    #expect(try service.store.task(id: imported.id)?.status == .someday)

    // A reminder in an app list moves between app lists, and back.
    _ = try service.setStatus(created.id, .waiting, now: now)
    let waiting = try #require(reminders.items[created.reminderID!]?.listID)
    #expect(reminders.lists[waiting] == "Waiting For · Tsunneko")
    _ = try service.setStatus(created.id, .next, now: now)
    #expect(reminders.items[created.reminderID!]?.listID == appList)
    #expect(try service.store.task(id: created.id)?.listID == appList)
    // One list per destination, created once.
    #expect(reminders.lists.count == 2)
    #expect(try service.store.appLists().count == 2)
  }

  @Test func mergingAnAlreadyDroppedTaskStillLogsWhereItWent() throws {
    var ids: [UUID] = []
    for title in ["Call the dentist", "Dentist call"] {
      let item = try service.capture(title, calendar: calendar, now: now)[0]
      _ = try service.clarify(
        item.id, Clarification(title: title, outcome: .next, areaID: work.id), now: now)
      ids.append(item.id)
    }
    _ = try service.setStatus(ids[1], .dropped, now: now)
    _ = try service.merge(ids[1], into: ids[0], now: now.addingTimeInterval(60))
    let drops = try service.store.history(since: now).filter {
      $0.taskId == ids[1] && $0.kind == .dropped
    }
    #expect(drops.map(\.detail) == ["next → dropped", "merged into \(ids[0])"])
  }

  @Test func mergeKeepsTheOlderTaskAndDropsTheDuplicate() throws {
    let older = try service.capture("Call the dentist", calendar: calendar, now: now)[0]
    _ = try service.clarify(
      older.id, Clarification(title: "Call the dentist", outcome: .next, areaID: work.id), now: now)
    let newer = try service.capture("Ring dentist to book", calendar: calendar, now: now)[0]
    try service.flagDuplicate(newer.id, of: older.id, now: now)
    #expect(try service.store.task(id: newer.id)?.possibleDuplicateOf == older.id)

    let kept = try service.merge(newer.id, into: older.id, now: now)
    #expect(kept.notes == "Merged: Ring dentist to book")
    #expect(reminders.items[kept.reminderID!]!.notes == "Merged: Ring dentist to book")
    #expect(try service.store.task(id: older.id)?.notes == "Merged: Ring dentist to book")
    // The inbox-only duplicate is hidden but still in the database.
    #expect(try service.store.tasks(statuses: [.inbox]).isEmpty)
    #expect(try service.store.task(id: newer.id)?.deletedAt == now)

    // A duplicate that already has a reminder is dropped, its reminder completed.
    let third = try service.capture("Dentist call", calendar: calendar, now: now)[0]
    _ = try service.clarify(
      third.id, Clarification(title: "Dentist call", outcome: .next, areaID: work.id), now: now)
    _ = try service.merge(third.id, into: older.id, now: now)
    let dropped = try #require(try service.store.task(id: third.id))
    #expect(dropped.status == .dropped && reminders.items[dropped.reminderID!]!.completed)
    // The kept task's flag clears only when it named the task merged into it.
    let fourth = try service.capture("Dentist again", calendar: calendar, now: now)[0]
    let fifth = try service.capture("Dentist once more", calendar: calendar, now: now)[0]
    try service.flagDuplicate(older.id, of: fourth.id, now: now)
    _ = try service.merge(fifth.id, into: older.id, now: now)
    #expect(try service.store.task(id: older.id)?.possibleDuplicateOf == fourth.id)
    _ = try service.merge(fourth.id, into: older.id, now: now)
    #expect(try service.store.task(id: older.id)?.possibleDuplicateOf == nil)
    // The merge logs one drop for it, saying where it went.
    let drops = try service.store.history(since: now).filter {
      $0.taskId == third.id && $0.kind == .dropped
    }
    #expect(drops.map(\.detail) == ["merged into \(older.id)"])
  }
}
