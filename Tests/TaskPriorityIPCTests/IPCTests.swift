import Foundation
import TaskPriorityCore
import TaskPriorityStore
import Testing

@testable import TaskPriorityIPC

/// Reminders in memory, like the store tests' fake.
final class FakeReminders: ReminderWriter, @unchecked Sendable {
  var items: [String: (title: String, listID: String, completed: Bool)] = [:]
  var lists: [String: String] = [:]
  private var next = 0

  func createReminder(title: String, notes: String, listID: String) throws -> String {
    next += 1
    items["R\(next)"] = (title, listID, false)
    return "R\(next)"
  }
  func updateReminder(id: String, title: String?, notes: String?, listID: String?) throws {
    if let title { items[id]!.title = title }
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

final class Counter: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  func bump() { lock.withLock { count += 1 } }
  var value: Int { lock.withLock { count } }
}

/// The app's side and tp-mcp's side over a real Unix socket, with an in-memory store.
@Suite(.serialized) struct IPCTests {
  let now = Date(timeIntervalSince1970: 1_797_000_000)
  let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }()
  let work = Area(name: "Work", kind: .work, weeklyHours: 40)
  let alpha: Project
  let reminders = FakeReminders()
  let changes = Counter()
  let directory: URL
  let server: IPCServer
  let client: IPCClient

  init() throws {
    alpha = Project(name: "Alpha", areaID: work.id, share: 0.5)
    let store = try Store.inMemory()
    try store.save(AreaRecord(work, at: now), at: now)
    try store.save(ProjectRecord(alpha, at: now), at: now)
    let service = TaskService(
      store: store, reminders: reminders,
      specialLists: { SpecialListIDs(someday: "L-someday", waiting: "L-waiting") })
    let (calendar, now, changes) = (calendar, now, changes)
    let handler = IPCHandler(
      service: service,
      engineContext: { now in
        try store.engineContext(
          now: now, calendar: calendar,
          workHours: [.weekly(weekdays: Set(1...7), startMinute: 0, endMinute: 24 * 60)],
          events: [])
      },
      changed: { changes.bump() }, calendar: calendar, clock: { now })
    directory = URL(fileURLWithPath: "/tmp").appendingPathComponent(
      "tp-ipc-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let path = directory.appendingPathComponent(IPCSocket.fileName).path
    server = IPCServer(path: path, handler: handler)
    try server.start()
    client = IPCClient(path: path, timeoutSeconds: 5)
  }

  func cleanUp() {
    server.stop()
    try? FileManager.default.removeItem(at: directory)
  }

  @Test func captureClarifyNowCompleteOverTheSocket() throws {
    defer { cleanUp() }
    guard case .tasks(let captured) = try client.send(.capture(text: "draft spec #alpha\nCall Ana"))
    else {
      Issue.record("capture failed")
      return
    }
    #expect(captured.map(\.title) == ["draft spec", "Call Ana"])
    #expect(captured[0].project == "Alpha" && captured[0].status == .inbox)
    #expect(!captured[0].inReminders && reminders.items.isEmpty)

    // Nothing is clarified yet, so there is nothing to pick.
    guard case .now(let empty) = try client.send(.now) else {
      Issue.record("now")
      return
    }
    #expect(empty.kind == .nothing)

    let answer = ClarifyRequest(
      id: captured[0].id, title: "Draft the spec outline", outcome: .next,
      estimate: Estimate(min: 30, likely: 60, max: 120))
    guard case .task(let clarified) = try client.send(.clarify(answer)) else {
      Issue.record("clarify failed")
      return
    }
    // The project parsed at capture is kept; the reminder goes in the project's list.
    #expect(clarified.project == "Alpha" && clarified.area == "Work" && clarified.status == .next)
    #expect(reminders.items.values.map(\.title) == ["Draft the spec outline"])
    #expect(reminders.lists[reminders.items.values.first!.listID] == "Alpha")

    guard case .now(let pick) = try client.send(.now) else {
      Issue.record("now")
      return
    }
    #expect(pick.kind == .task && pick.task?.id == captured[0].id && pick.why != nil)

    guard case .list(let listed) = try client.send(.list(ListRequest())) else {
      Issue.record("list")
      return
    }
    #expect(listed.tasks.map(\.title).sorted() == ["Call Ana", "Draft the spec outline"])
    #expect(listed.projects.map(\.name) == ["Alpha"] && listed.areas == ["Work"])

    guard case .task(let done) = try client.send(.complete(id: captured[0].id)) else {
      Issue.record("complete")
      return
    }
    #expect(done.status == .done && reminders.items.values.first!.completed)
    #expect(changes.value == 3)  // capture, clarify, complete; reads change nothing
  }

  @Test func errorsComeBackAsFailures() throws {
    defer { cleanUp() }
    let missing = UUID()
    #expect(try client.send(.complete(id: missing)) == .failure("No task with id \(missing)."))
    guard case .tasks(let items) = try client.send(.capture(text: "Call Ana")) else {
      Issue.record("capture")
      return
    }
    let unknown = ClarifyRequest(id: items[0].id, outcome: .next, project: "Nope")
    guard case .failure(let message) = try client.send(.clarify(unknown)) else {
      Issue.record("expected a failure")
      return
    }
    #expect(message.contains("No project named Nope") && message.contains("Alpha"))
    // Snoozing needs a preset or a time; a preset resolves against the injected clock.
    guard case .failure = try client.send(.snooze(SnoozeRequest(id: items[0].id))) else {
      Issue.record("expected a failure")
      return
    }
    guard
      case .task(let snoozed) = try client.send(
        .snooze(SnoozeRequest(id: items[0].id, preset: "oneHour", resumeNote: "dial in")))
    else {
      Issue.record("snooze")
      return
    }
    #expect(snoozed.snoozedUntil == now.addingTimeInterval(3600))
    #expect(snoozed.resumeNote == "dial in")
    #expect(reminders.items.isEmpty)
  }

  @Test func socketIsPrivateAndClientSeesWhenTheAppIsNotRunning() throws {
    defer { cleanUp() }
    let attributes = try FileManager.default.attributesOfItem(atPath: server.path)
    #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    server.stop()
    #expect(!FileManager.default.fileExists(atPath: server.path))
    #expect(throws: IPCError.notRunning(server.path)) { try client.send(.now) }
  }

  @Test func datesAcceptLocalAndOffsetForms() throws {
    let request = try IPCCoding.decoder().decode(
      SnoozeRequest.self,
      from: Data(#"{"id":"\#(UUID().uuidString)","until":"2026-12-07T09:30+01:00"}"#.utf8))
    #expect(request.until == Date(timeIntervalSince1970: 1_796_632_200))
    #expect(IPCCoding.parseDate("2026-12-07T09:30") != nil)
    #expect(IPCCoding.parseDate("next tuesday") == nil)
  }
}
