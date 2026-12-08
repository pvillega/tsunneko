import Foundation
import Testing

@testable import TaskPriorityStore

@Suite struct UnusedListsTests {
  let now = Date(timeIntervalSince1970: 1_797_000_000)

  @Test func runsEveryFifteenDays() {
    let day: TimeInterval = 24 * 3600
    #expect(UnusedLists.isDue(lastCheck: nil, now: now))
    #expect(!UnusedLists.isDue(lastCheck: now.addingTimeInterval(-14.9 * day), now: now))
    #expect(UnusedLists.isDue(lastCheck: now.addingTimeInterval(-15 * day), now: now))
  }

  @Test func flagsListsWithNoOpenRemindersAndKeepsTheirCompletedOnes() {
    let reminders = [
      ReminderEntry(id: "1", listID: "L-busy", title: "Open"),
      ReminderEntry(id: "2", listID: "L-busy", title: "Done", isCompleted: true),
      ReminderEntry(id: "3", listID: "L-trip", title: "Packed", isCompleted: true),
      ReminderEntry(id: "4", listID: "L-app", title: "Done", isCompleted: true),
      ReminderEntry(id: "5", listID: "L-kept", title: "Done", isCompleted: true),
    ]
    let candidates = UnusedLists.candidates(
      listIDs: ["L-trip", "L-busy", "L-empty", "L-app", "L-kept"], reminders: reminders,
      excluded: ["L-app", "L-kept"])
    #expect(candidates.map(\.listID) == ["L-trip", "L-empty"])
    #expect(candidates[0].completed.map(\.id) == ["3"] && !candidates[0].isEmpty)
    #expect(candidates[1].isEmpty)
  }
}
