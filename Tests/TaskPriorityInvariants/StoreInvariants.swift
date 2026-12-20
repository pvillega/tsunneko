import Foundation
import PropertyBased
import TaskPriorityCore
import TaskPriorityStore
import Testing

/// One thing the app or the owner does. Indexes pick among the tasks that exist at that step.
enum StoreAction: CustomStringConvertible {
  case capture(Int)
  case clarify(Int, outcome: Int, inProject: Bool)
  case complete(Int)
  case setStatus(Int, TaskItem.Status)
  case merge(Int, into: Int)
  /// The owner completes or un-completes the reminder in Reminders.
  case ownerCompletes(Int, Bool)
  /// The owner deletes the reminder in Reminders.
  case ownerDeletes(Int)
  /// The owner adds a reminder to one of their lists that has a role.
  case ownerAdds(Int)
  case sync

  var description: String {
    switch self {
    case .capture(let phrase): "capture(\(phrase))"
    case .clarify(let task, let outcome, let inProject):
      "clarify(\(task), outcome: \(outcome), inProject: \(inProject))"
    case .complete(let task): "complete(\(task))"
    case .setStatus(let task, let status): "setStatus(\(task), \(status))"
    case .merge(let task, let keep): "merge(\(task), into: \(keep))"
    case .ownerCompletes(let task, let completed): "ownerCompletes(\(task), \(completed))"
    case .ownerDeletes(let task): "ownerDeletes(\(task))"
    case .ownerAdds(let phrase): "ownerAdds(\(phrase))"
    case .sync: "sync"
    }
  }
}

/// Reminders in memory. Like the real writer it has no delete; only the owner removes reminders.
final class ModelReminders: ReminderWriter, @unchecked Sendable {
  struct Item {
    var title: String
    var notes = ""
    var listID: String
    var completed = false
  }
  var items: [String: Item] = [:]
  /// Every write the app makes, so a write where none belongs shows.
  var writes = 0
  /// Lists the app created, and every list it put a reminder into or moved one out of, for
  /// STORE-6.
  var appLists: Set<String> = []
  var writtenTo: [String] = []
  private var next = 0

  func createReminder(title: String, notes: String, listID: String) throws -> String {
    next += 1
    writes += 1
    writtenTo.append(listID)
    items["R\(next)"] = Item(title: title, notes: notes, listID: listID)
    return "R\(next)"
  }
  func updateReminder(id: String, title: String?, notes: String?, listID: String?) throws {
    writes += 1
    if let listID {
      writtenTo.append(listID)
      // A move out of a list counts against that list too.
      if let from = items[id]?.listID { writtenTo.append(from) }
    }
    if let title { items[id]?.title = title }
    if let notes { items[id]?.notes = notes }
    if let listID { items[id]?.listID = listID }
  }
  func setCompleted(id: String, _ completed: Bool) throws {
    writes += 1
    items[id]?.completed = completed
  }
  func stopRepeating(id: String) throws { writes += 1 }
  func createList(title: String) throws -> String {
    next += 1
    writes += 1
    appLists.insert("L\(next)")
    return "L\(next)"
  }
  func ownerAdd(title: String, listID: String) {
    next += 1
    items["O\(next)"] = Item(title: title, listID: listID)
  }
  var entries: [ReminderEntry] {
    items.map {
      ReminderEntry(
        id: $0.key, listID: $0.value.listID, title: $0.value.title, notes: $0.value.notes,
        isCompleted: $0.value.completed)
    }
  }
}

/// The store, the task service and Reminders, driven by a sequence of actions, with the rules
/// checked after every step.
final class StoreRun {
  static let phrases = ["Call Ana", "Draft spec #alpha", "Water plants @home", "Pay bill tomorrow"]
  static let ownerList = "L-owner"
  let store: Store
  let reminders = ModelReminders()
  let service: TaskService
  let work = Area(name: "Work", kind: .work, weeklyHours: 40)
  let home = Area(name: "Home", kind: .personal, weeklyHours: 10)
  let alpha: Project
  var calendar = Calendar(identifier: .gregorian)
  var now = Date(timeIntervalSince1970: 1_797_000_000)
  /// Every task row that has existed, so a hard delete shows as a row that is gone.
  var created: Set<UUID> = []
  var reached: Set<String> = []

  init() throws {
    calendar.timeZone = TimeZone(identifier: "UTC")!
    alpha = Project(name: "Alpha", areaID: work.id, share: 0.5)
    store = try Store.inMemory()
    try store.save(AreaRecord(work, at: now), at: now)
    try store.save(AreaRecord(home, at: now), at: now)
    try store.save(ProjectRecord(alpha, at: now), at: now)
    service = TaskService(store: store, reminders: reminders)
  }

  func pick(_ index: Int, _ tasks: [TaskRecord]) -> TaskRecord? {
    tasks.isEmpty ? nil : tasks[index % tasks.count]
  }

  func run(_ action: StoreAction) throws {
    now = now.addingTimeInterval(60)
    let tasks = try store.tasks()
    switch action {
    case .capture(let phrase):
      let before = reminders.writes
      let made = try service.capture(Self.phrases[phrase], calendar: calendar, now: now)
      created.formUnion(made.map(\.id))
      // STORE-2 · C20, Q2: capture lands in SQLite only; nothing reaches Reminders until clarify.
      #expect(reminders.writes == before, "STORE-2 · Q2: capture wrote to Reminders")
    case .clarify(let index, let outcome, let inProject):
      guard let task = pick(index, tasks.filter { $0.status == .inbox }) else { return }
      let outcomes: [Clarification.Outcome] = [
        .next, .waiting(who: "Ana", followUp: nil), .someday, .done, .drop,
      ]
      try service.clarify(
        task.id,
        Clarification(
          title: task.title, outcome: outcomes[outcome], areaID: home.id,
          projectID: inProject ? alpha.id : nil), now: now)
    case .complete(let index):
      guard let task = pick(index, tasks) else { return }
      try service.complete(task.id, now: now)
    case .setStatus(let index, let status):
      guard let task = pick(index, tasks.filter { $0.status != .inbox }) else { return }
      try service.setStatus(task.id, status, now: now)
    case .merge(let index, let keepIndex):
      guard let duplicate = pick(index, tasks), let keep = pick(keepIndex, tasks),
        duplicate.id != keep.id
      else { return }
      if duplicate.reminderID == nil { reached.insert("merge of an item not in Reminders") }
      try service.merge(duplicate.id, into: keep.id, now: now)
    case .ownerCompletes(let index, let completed):
      guard let task = pick(index, tasks.filter { $0.reminderID != nil }) else { return }
      if !completed && (task.status == .done || task.status == .dropped) {
        reached.insert("owner reopens a closed task")
      }
      reminders.items[task.reminderID!]?.completed = completed
    case .ownerDeletes(let index):
      guard let task = pick(index, tasks.filter { $0.reminderID != nil }) else { return }
      reminders.items[task.reminderID!] = nil
    case .ownerAdds(let phrase):
      reminders.ownerAdd(title: Self.phrases[phrase], listID: Self.ownerList)
    case .sync:
      try sync()
    }
    checkNoHardDeletes()
    // STORE-6 · C21, plan section 6: the app never adds a reminder to the owner's lists, and never
    // moves one into or out of them.
    for list in reminders.writtenTo where !reminders.appLists.contains(list) {
      Issue.record("STORE-6 · C21: the app moved or added a reminder in the owner's list \(list)")
    }
    if reminders.items.values.contains(where: { $0.listID == Self.ownerList })
      && tasks.contains(where: { $0.listID == Self.ownerList && $0.status != .inbox })
    {
      reached.insert("owner's reminder clarified")
    }
    reminders.writtenTo.removeAll()
    try checkClosedRemindersAreCompleted(after: action, tasks: tasks)
  }

  /// STORE-5 · Q4, C25: the app's Done and Drop complete the task's reminder at once. Checked
  /// before any sync, which would reopen a task whose reminder was left open.
  func checkClosedRemindersAreCompleted(after action: StoreAction, tasks: [TaskRecord]) throws {
    let closedNow = try store.tasks().filter { $0.status == .done || $0.status == .dropped }
    let closedBefore = Set(tasks.filter { $0.status == .done || $0.status == .dropped }.map(\.id))
    switch action {
    case .clarify, .complete, .setStatus, .merge: break
    default: return
    }
    for task in closedNow where !closedBefore.contains(task.id) {
      guard let id = task.reminderID, let reminder = reminders.items[id] else { continue }
      reached.insert("closed in the app")
      #expect(
        reminder.completed, "STORE-5 · Q4: \(task.title) is \(task.status), its reminder is open")
    }
  }

  func roles() throws -> [String: ListRole] {
    var roles: [String: ListRole] = [Self.ownerList: .area(home.id)]
    for list in try store.appLists() {
      switch list.kind {
      case .area: roles[list.listID] = .area(list.ownerId!)
      case .project: roles[list.listID] = .project(list.ownerId!)
      case .someday: roles[list.listID] = .someday
      case .waiting: roles[list.listID] = .waiting
      }
    }
    return roles
  }

  func sync() throws {
    let deletedBefore = try created.filter { try store.task(id: $0)?.deletedAt != nil }
    let result = try store.reconcile(
      reminders: reminders.entries, roles: roles(), projectAreas: [alpha.id: work.id], now: now)
    try store.apply(result, at: now)
    created.formUnion(result.imported.map(\.id))
    if !result.imported.isEmpty { reached.insert("import") }
    // STORE-3 · Q9: reconcile never deletes, not even a row whose reminder is gone.
    let deletedAfter = try created.filter { try store.task(id: $0)?.deletedAt != nil }
    #expect(deletedAfter == deletedBefore, "STORE-3 · Q9: sync soft-deleted task rows")
    // STORE-3 · Q9: a reminder missing from Reminders flags its row as orphaned. Done and dropped
    // rows are left out: they are not shown anywhere, so there is nothing to flag.
    for task in try store.tasks() where task.status != .done && task.status != .dropped {
      guard let id = task.reminderID, reminders.items[id] == nil else { continue }
      reached.insert("orphan")
      #expect(task.orphanedAt != nil, "STORE-3 · Q9: \(task.title) lost its reminder unflagged")
    }
    // STORE-4 · Q9: once SQLite is in line with Reminders, an unchanged Reminders changes nothing.
    let again = try store.reconcile(
      reminders: reminders.entries, roles: roles(), projectAreas: [alpha.id: work.id], now: now)
    #expect(again.isEmpty, "STORE-4 · Q9: a second sync changed \(again.updated.map(\.title))")
    // STORE-5 · C25, Q4, Q9: after a sync, done and dropped agree with the reminder's completion,
    // so a drop or a Done is undone by un-completing the reminder (Q4, decided 12 Dec 2026).
    for task in try store.tasks() where task.orphanedAt == nil {
      guard let id = task.reminderID, let reminder = reminders.items[id] else { continue }
      let closed = task.status == .done || task.status == .dropped
      #expect(
        reminder.completed == closed,
        "STORE-5 · C25: \(task.title) is \(task.status), its reminder completed \(reminder.completed)"
      )
    }
  }

  /// STORE-1 · Q4, C25: no task row is ever hard-deleted.
  func checkNoHardDeletes() {
    for id in created {
      #expect((try? store.task(id: id)) != nil, "STORE-1 · Q4: task \(id) was hard-deleted")
    }
  }
}

let storeActionGen: Generator<StoreAction, AnySequence<Any>> = zip(
  Gen.int(in: 0...8), Gen.int(in: 0...9), Gen.int(in: 0...9), Gen.int(in: 0...4), Gen.bool,
  oneOf([TaskItem.Status.next, .waiting, .someday, .done, .dropped, .inbox])
).map { kind, first, second, outcome, flag, status -> StoreAction in
  switch kind {
  case 0: .capture(first % StoreRun.phrases.count)
  case 1: .clarify(first, outcome: outcome, inProject: flag)
  case 2: .complete(first)
  case 3: .setStatus(first, status)
  case 4: .merge(first, into: second)
  case 5: .ownerCompletes(first, flag)
  case 6: .ownerDeletes(first)
  case 7: .ownerAdds(first % StoreRun.phrases.count)
  default: .sync
  }
}.eraseToAny()

@Suite struct StoreInvariants {
  @Test(
    "STORE-1 · Q4 C25, STORE-2 · Q2, STORE-3 STORE-4 · Q9, STORE-5 · C25, STORE-6 · C21: Reminders and SQLite stay in step"
  )
  func actionsAndSyncsNeverDelete() async {
    let reach = Reach()
    await propertyCheck(count: 200, input: storeActionGen.array(of: 0...30)) { actions in
      let run = try StoreRun()
      for action in actions { try run.run(action) }
      try run.sync()
      reach.record(run.reached)
    }
    for shortfall in reach.shortfalls(
      after: 200,
      [
        "owner reopens a closed task": 0.03, "owner's reminder clarified": 0.05,
        "closed in the app": 0.2, "orphan": 0.1,
        "merge of an item not in Reminders": 0.06,
        "import": 0.5,
      ])
    {
      Issue.record("STORE inputs: \(shortfall)")
    }
  }
}
