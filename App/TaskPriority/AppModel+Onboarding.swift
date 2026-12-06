import Foundation
import TaskPriorityApple
import TaskPriorityCore
import TaskPriorityStore

/// Onboarding (C27, R2-Q7): calendar classification in SQLite only, then mapping existing Reminders
/// lists into the new structure with a preview and a snapshot first. Calendar is never written.
extension AppModel {
  /// What the owner chose for one existing Reminders list.
  enum ListChoice: Hashable {
    case splitLater
    case area(UUID)
    case project(UUID)
    case newProject(name: String, areaID: UUID)
    case someday
    case somedayProjects
    case waiting
    case rituals
  }

  struct Series: Identifiable, Hashable {
    var id: String
    var title: String
    var calendar: String
    var isAllDay: Bool
    var occurrences: Int
    var next: Date
  }

  var needsOnboarding: Bool { areas.isEmpty }

  /// The roles already saved, so reopening the wizard starts from them instead of "Split later".
  var savedListChoices: [String: ListChoice] {
    var choices: [String: ListChoice] = [:]
    for area in areas { if let list = area.reminderListID { choices[list] = .area(area.id) } }
    for project in projects {
      if let list = project.reminderListID { choices[list] = .project(project.id) }
    }
    for (choice, key) in Self.listKeys {
      if let list = UserDefaults.standard.string(forKey: key) { choices[list] = choice }
    }
    return choices
  }

  /// Recurring and all-day series from a month back to three months ahead, for classification.
  func calendarSeries(now: Date = Date()) -> [Series] {
    let start = Calendar.current.date(byAdding: .day, value: -30, to: now)!
    let end = Calendar.current.date(byAdding: .day, value: 90, to: now)!
    let names = Dictionary(uniqueKeysWithValues: bridge.calendars().map { ($0.id, $0.title) })
    let events = bridge.events(in: DateInterval(start: start, end: end))
      .filter { $0.isAllDay || $0.isRecurring }
    return Dictionary(grouping: events, by: \.key.seriesID).compactMap { id, group in
      guard let first = group.min(by: { $0.start < $1.start }) else { return nil }
      let upcoming = group.filter { $0.end > now }.min { $0.start < $1.start } ?? first
      return Series(
        id: id, title: first.title, calendar: names[first.calendarID] ?? "",
        isAllDay: first.isAllDay,
        occurrences: group.count, next: upcoming.start)
    }
    .sorted { ($0.isAllDay ? 0 : 1, $0.title) < ($1.isAllDay ? 0 : 1, $1.title) }
  }

  var classifications: [String: EventClassification] {
    _ = revision
    return (try? store.classifications()) ?? [:]
  }

  func classify(_ series: Series, _ value: EventClassification?) {
    perform {
      try store.setClassification(value, seriesID: series.id, title: series.title, at: Date())
    }
  }

  struct ListPreview: Identifiable {
    var id: String
    var title: String
    var open: Int
    var outcome: String
  }

  /// What applying the mapping would do, list by list, before anything changes.
  func preview(_ choices: [String: ListChoice], asNext: Bool) async -> [ListPreview] {
    let entries = await bridge.reminderEntries()
    let saved = savedListChoices
    return bridge.reminderLists().map { list in
      let open = entries.filter { $0.listID == list.id && !$0.isCompleted }.count
      let outcome: String
      let becomes =
        open == 1
        ? "1 reminder becomes \(asNext ? "a next action" : "an inbox item")"
        : "\(open) reminders become \(asNext ? "next actions" : "inbox items")"
      switch choices[list.id] ?? .splitLater {
      case .splitLater where saved[list.id] != nil:
        outcome = "Role removed; its tasks stay, new reminders here are no longer imported"
      case .splitLater: outcome = "Left alone for now"
      case .area(let id):
        let name = areas.first { $0.id == id }?.name ?? "area"
        outcome = "\(name) single actions; \(becomes)"
      case .project(let id):
        let name = projects.first { $0.id == id }?.name ?? "project"
        outcome = "Project \"\(name)\"; \(becomes)"
      case .newProject(let name, _):
        outcome = "New project \"\(name)\"; \(becomes)"
      case .someday: outcome = "Someday / Maybe; \(open) \(open == 1 ? "item" : "items")"
      case .somedayProjects:
        outcome = "Someday projects list; \(open) \(open == 1 ? "item" : "items")"
      case .waiting: outcome = "Waiting For; \(open) \(open == 1 ? "item" : "items")"
      case .rituals: outcome = "Rituals list (not imported)"
      }
      return ListPreview(id: list.id, title: list.title, open: open, outcome: outcome)
    }
  }

  /// Takes a snapshot of every reminder, records the mapping, then syncs. Reminders are not moved
  /// or edited: lists keep their contents and gain a role.
  func applyOnboarding(_ choices: [String: ListChoice], asNext: Bool) async -> String {
    let now = Date()
    do {
      let snapshot = await bridge.snapshot(reason: "onboarding apply", at: now)
      let url = try sync.snapshots.write(snapshot)
      var nextLists = Set<String>()
      let saved = savedListChoices
      for (listID, choice) in choices {
        // A changed choice replaces the list's old role, including "Split later" on a mapped list.
        if let old = saved[listID], old != choice { try clearRole(old, of: listID, at: now) }
        switch choice {
        case .splitLater: break
        case .area(let id):
          guard var area = areas.first(where: { $0.id == id }) else { continue }
          area.reminderListID = listID
          try store.save(area, at: now)
          if asNext { nextLists.insert(listID) }
        case .project(let id):
          guard var project = projects.first(where: { $0.id == id }) else { continue }
          if project.reminderListID != listID {
            project.reminderListID = listID
            try store.save(project, at: now)
          }
          if asNext { nextLists.insert(listID) }
        case .newProject(let name, let areaID):
          // Applying twice must not create a second project for the same list.
          if projects.contains(where: { $0.reminderListID == listID }) {
            if asNext { nextLists.insert(listID) }
            continue
          }
          try store.save(
            ProjectRecord(
              Project(name: name, areaID: areaID, share: 0.1), reminderListID: listID, at: now),
            at: now)
          if asNext { nextLists.insert(listID) }
        case .someday: UserDefaults.standard.set(listID, forKey: "list.someday")
        case .somedayProjects: UserDefaults.standard.set(listID, forKey: "list.somedayProjects")
        case .waiting: UserDefaults.standard.set(listID, forKey: "list.waiting")
        case .rituals: UserDefaults.standard.set(listID, forKey: "list.rituals")
        }
      }
      let report = try await sync.syncNow(now: now, importAsNext: nextLists)
      changed()
      let imported = report?.result.imported.count ?? 0
      return
        "Snapshot saved (\(url.lastPathComponent)). Imported \(imported) \(imported == 1 ? "reminder" : "reminders")."
    } catch {
      return "Onboarding failed: \(error)"
    }
  }

  /// Removes one saved role from a list. Tasks already imported keep their area or project.
  private func clearRole(_ role: ListChoice, of listID: String, at now: Date) throws {
    switch role {
    case .area(let id):
      guard var area = areas.first(where: { $0.id == id }), area.reminderListID == listID
      else { return }
      area.reminderListID = nil
      try store.save(area, at: now)
    case .project(let id):
      guard var project = projects.first(where: { $0.id == id }), project.reminderListID == listID
      else { return }
      project.reminderListID = nil
      try store.save(project, at: now)
    case .someday, .somedayProjects, .waiting, .rituals:
      let key = Self.listKeys[role]!
      if UserDefaults.standard.string(forKey: key) == listID {
        UserDefaults.standard.removeObject(forKey: key)
      }
    case .splitLater, .newProject: break
    }
  }

  private static let listKeys: [ListChoice: String] = [
    .someday: "list.someday", .somedayProjects: "list.somedayProjects", .waiting: "list.waiting",
    .rituals: "list.rituals",
  ]

  /// Restore drill: recreates reminders missing since `snapshotURL` and remaps SQLite rows to them.
  func restore(from snapshotURL: URL) -> String {
    do {
      let snapshot = try sync.snapshots.read(snapshotURL)
      let result = try bridge.restoreMissing(from: snapshot)
      try store.remapReminderIDs(result.mapping, now: Date())
      changed()
      let count = result.mapping.count
      var text = "Recreated \(count) \(count == 1 ? "reminder" : "reminders")."
      if !result.listsCreated.isEmpty {
        text += " New lists: \(result.listsCreated.joined(separator: ", "))."
      }
      if !result.recurrenceDropped.isEmpty {
        text +=
          " Repeat rules not restored for: \(result.recurrenceDropped.joined(separator: ", "))."
      }
      return text
    } catch {
      return "Restore failed: \(error)"
    }
  }
}
