import Foundation
import TaskPriorityApple
import TaskPriorityStore

/// The owner's lists against task-priority's own (plan section 6): every 15 days the owner's
/// lists with nothing open are flagged for review. Nothing is deleted unless the owner confirms,
/// and only a list with no reminders at all can be deleted.
extension AppModel {
  /// Lists task-priority created: its area, project, Waiting For and Someday / Maybe lists.
  var appListIDs: Set<String> {
    _ = revision
    return Set(((try? store.appLists()) ?? []).map(\.listID))
  }

  /// Flagged lists that still have nothing open, with their completed reminders.
  func unusedListCandidates() async -> [UnusedLists.Candidate] {
    let flagged = Set(UserDefaults.app.stringArray(forKey: Self.flaggedKey) ?? [])
    guard !flagged.isEmpty else { return [] }
    let ids = bridge.reminderLists().map(\.id).filter(flagged.contains)
    return UnusedLists.candidates(
      listIDs: ids, reminders: await bridge.reminderEntries(listIDs: Set(ids)),
      excluded: excludedFromCheck)
  }

  /// How many lists are flagged, for the notice in the menu-bar window.
  var flaggedListCount: Int {
    _ = revision
    return UserDefaults.app.stringArray(forKey: Self.flaggedKey)?.count ?? 0
  }

  /// Runs the check when it is on and 15 days have passed since the last one.
  func checkUnusedListsIfDue(now: Date) {
    let last = UserDefaults.app.object(forKey: Self.lastCheckKey) as? Date
    guard settings.checksUnusedLists, UnusedLists.isDue(lastCheck: last, now: now) else { return }
    Task { await checkUnusedLists(now: now) }
  }

  func checkUnusedLists(now: Date) async {
    let lists = bridge.reminderLists().map(\.id)
    let candidates = UnusedLists.candidates(
      listIDs: lists, reminders: await bridge.reminderEntries(), excluded: excludedFromCheck)
    UserDefaults.app.set(candidates.map(\.listID), forKey: Self.flaggedKey)
    UserDefaults.app.set(now, forKey: Self.lastCheckKey)
    changed()
  }

  /// The owner keeps the list: it is not flagged again.
  func keepList(_ listID: String) {
    var kept = UserDefaults.app.stringArray(forKey: Self.keptKey) ?? []
    kept.append(listID)
    UserDefaults.app.set(kept, forKey: Self.keptKey)
    unflag(listID)
  }

  /// Deletes a list the owner confirmed. The bridge refuses a list that holds any reminder.
  func deleteEmptyList(_ listID: String) async {
    do {
      try await bridge.removeEmptyList(id: listID)
      unflag(listID)
    } catch {
      lastError = "The list was not deleted: \(error)"
    }
  }

  private func unflag(_ listID: String) {
    let flagged = UserDefaults.app.stringArray(forKey: Self.flaggedKey) ?? []
    UserDefaults.app.set(flagged.filter { $0 != listID }, forKey: Self.flaggedKey)
    changed()
  }

  /// Never flagged: the app's own lists, the Rituals list and lists the owner kept.
  private var excludedFromCheck: Set<String> {
    var excluded = appListIDs.union(UserDefaults.app.stringArray(forKey: Self.keptKey) ?? [])
    if let rituals = UserDefaults.app.string(forKey: "list.rituals") { excluded.insert(rituals) }
    return excluded
  }

  private static let flaggedKey = "lists.unusedFlagged"
  private static let keptKey = "lists.kept"
  private static let lastCheckKey = "lists.unusedLastCheck"
}
