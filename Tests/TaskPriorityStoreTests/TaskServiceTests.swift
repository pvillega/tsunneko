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
  private var next = 0

  func createReminder(title: String, notes: String, listID: String) throws -> String {
    next += 1
    items["R\(next)"] = Item(title: title, notes: notes, listID: listID)
    return "R\(next)"
  }
  func updateReminder(id: String, title: String?, notes: String?, listID: String?) throws {
    if let title { items[id]!.title = title }
    if let notes { items[id]!.notes = notes }
    if let listID { items[id]!.listID = listID }
  }
  func setCompleted(id: String, _ completed: Bool) throws { items[id]!.completed = completed }
  func stopRepeating(id: String) throws {}
  func createList(title: String) throws -> String {
    next += 1
    lists["L\(next)"] = title
    return "L\(next)"
  }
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

  @Test func nextActionWithoutAreaIsRefused() throws {
    let item = try service.capture("something", calendar: calendar, now: now)[0]
    #expect(throws: TaskServiceError.needsArea) {
      try service.clarify(item.id, Clarification(title: "Something", outcome: .next), now: now)
    }
    #expect(reminders.items.isEmpty)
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
  }
}
