import Foundation

/// The check for the owner's lists that have nothing left to do (plan section 6). It only flags:
/// the owner decides each list, and a list with completed reminders is never deleted by the app.
public enum UnusedLists {
  /// How often the check runs.
  public static let interval: TimeInterval = 15 * 24 * 3600

  /// A list with no open reminders, and the completed ones it still holds.
  public struct Candidate: Hashable, Sendable {
    public var listID: String
    public var completed: [ReminderEntry]

    /// Only a list with nothing in it at all can be offered for deletion.
    public var isEmpty: Bool { completed.isEmpty }
  }

  /// Whether a check is due: never run, or run `interval` or more before `now`.
  public static func isDue(lastCheck: Date?, now: Date) -> Bool {
    guard let lastCheck else { return true }
    return now.timeIntervalSince(lastCheck) >= interval
  }

  /// The lists in `listIDs`, in that order, with no open reminder, except those in `excluded`
  /// (the app's own lists, Rituals and lists the owner chose to keep).
  public static func candidates(
    listIDs: [String], reminders: [ReminderEntry], excluded: Set<String>
  ) -> [Candidate] {
    let byList = Dictionary(grouping: reminders, by: \.listID)
    return listIDs.compactMap { listID in
      guard !excluded.contains(listID) else { return nil }
      let entries = byList[listID] ?? []
      guard !entries.contains(where: { !$0.isCompleted }) else { return nil }
      return Candidate(listID: listID, completed: entries)
    }
  }
}
