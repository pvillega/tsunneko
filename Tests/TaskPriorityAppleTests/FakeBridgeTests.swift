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
}
