import Foundation
import TaskPriorityApple
import TaskPriorityCore
import TaskPriorityIntelligence
import TaskPriorityStore

/// Onboarding (C27, R2-Q7): calendar classification in SQLite only, then mapping existing Reminders
/// lists into the new structure with a preview and a snapshot first. Calendar is never written.
extension AppModel {
  /// What the owner chose for one existing Reminders list.
  enum ListChoice: Hashable {
    case notUsed
    case area(UUID)
    case project(UUID)
    case newProject(name: String, areaID: UUID)
    case someday
    case somedayProjects
    case waiting
    case rituals
  }

  var needsOnboarding: Bool { areas.isEmpty }

  /// The roles already saved, so reopening the wizard starts from them instead of "Not used".
  var savedListChoices: [String: ListChoice] {
    var choices: [String: ListChoice] = [:]
    for area in areas { if let list = area.reminderListID { choices[list] = .area(area.id) } }
    for project in projects {
      if let list = project.reminderListID { choices[list] = .project(project.id) }
    }
    for (choice, key) in Self.listKeys {
      if let list = UserDefaults.app.string(forKey: key) { choices[list] = choice }
    }
    return choices
  }

  // MARK: Areas

  /// Work, Personal and Free time, created when the wizard opens with no areas yet.
  func seedDefaultAreas() {
    guard areas.isEmpty else { return }
    let now = AppClock.now
    perform {
      for (offset, area) in [
        Area(name: "Work", kind: .work, weeklyHours: 40),
        Area(name: "Personal", kind: .personal, weeklyHours: 10),
        Area(name: "Free time", kind: .freeTime, weeklyHours: 10),
      ].enumerated() {
        // Distinct creation times keep the wizard's order: Work, Personal, Free time.
        let at = now.addingTimeInterval(Double(offset))
        try store.save(AreaRecord(area, at: at), at: at)
      }
    }
  }

  /// Every area can be removed except the last work area, so Work always exists. Areas that
  /// already hold a list or projects stay, so nothing is left without an area.
  func canRemove(_ area: AreaRecord) -> Bool {
    !isLastWorkArea(area) && area.reminderListID == nil
      && !projects.contains { $0.areaId == area.id }
  }

  func isLastWorkArea(_ area: AreaRecord) -> Bool {
    area.kind == .work && areas.filter { $0.kind == .work }.count == 1
  }

  func removeArea(_ area: AreaRecord) {
    guard canRemove(area) else { return }
    perform { try store.softDelete("area", id: area.id, at: AppClock.now) }
  }

  // MARK: Calendar classification

  /// Recurring and all-day series from a month back to three months ahead, for classification.
  func calendarSeries(now: Date = AppClock.now) -> [CalendarSeries] {
    let start = Calendar.current.date(byAdding: .day, value: -30, to: now)!
    let end = Calendar.current.date(byAdding: .day, value: 90, to: now)!
    let window = DateInterval(start: start, end: end)
    return CalendarSeries.group(
      bridge.events(in: window), now: now, calendar: .current, window: window)
  }

  var classifications: [String: EventClassification] {
    _ = revision
    return (try? store.classifications()) ?? [:]
  }

  /// Series whose class was filled in for the owner (from names, or same-day propagation) and
  /// not yet looked at. Kept in preferences: it is wizard state, not task data.
  var classificationsToReview: Set<String> {
    _ = revision
    return Set(UserDefaults.app.stringArray(forKey: Self.toReviewKey) ?? [])
  }

  private func setToReview(_ ids: Set<String>) {
    UserDefaults.app.set(ids.sorted(), forKey: Self.toReviewKey)
  }

  /// The owner's own choice: stored, and no longer marked for review.
  func classify(
    _ series: CalendarSeries, _ value: EventClassification?, among all: [CalendarSeries]
  ) {
    perform {
      try store.setClassification(value, seriesID: series.id, title: series.title, at: AppClock.now)
    }
    setToReview(classificationsToReview.subtracting([series.id]))
    changed()
    if let value { propagateSameDay(from: series, value, among: all) }
  }

  func confirmClassification(_ series: CalendarSeries) {
    setToReview(classificationsToReview.subtracting([series.id]))
    changed()
  }

  /// Fills in defaults from each entry's own name (holidays, birthdays, anniversaries) for series
  /// never classified or prefilled before, and marks them for review. A series the owner later sets
  /// back to "Not set" is not prefilled again.
  func prefillClassifications(_ series: [CalendarSeries]) {
    var seen = Set(UserDefaults.app.stringArray(forKey: Self.prefilledKey) ?? [])
    var review = classificationsToReview
    let current = classifications
    let now = AppClock.now
    perform {
      for item in series where current[item.id] == nil && !seen.contains(item.id) {
        seen.insert(item.id)
        guard
          let suggestion = EventClassification.suggested(name: item.title)
        else { continue }
        try store.setClassification(suggestion, seriesID: item.id, title: item.title, at: now)
        review.insert(item.id)
      }
    }
    UserDefaults.app.set(seen.sorted(), forKey: Self.prefilledKey)
    setToReview(review)
    changed()
  }

  /// Off until `tp-eval docs/research/model-eval/same-day.json apple-same-day` passes on the
  /// owner's Mac; then `defaults write dev.pvillega.taskpriority onboarding.sameDayPropagation
  /// -bool true` turns it on.
  static var sameDayPropagationEnabled: Bool {
    UserDefaults.app.bool(forKey: "onboarding.sameDayPropagation")
  }

  /// Asks Apple's on-device model whether unclassified all-day entries on the same day in other
  /// calendars are the same occasion, and gives those the same class, marked for review.
  private func propagateSameDay(
    from series: CalendarSeries, _ value: EventClassification, among all: [CalendarSeries]
  ) {
    guard Self.sameDayPropagationEnabled, #available(macOS 26, *),
      AppleSameDayMatcher.isAvailable
    else { return }
    let current = classifications
    let candidates = series.sameDayCandidates(in: all).filter { current[$0.id] == nil }
    guard !candidates.isEmpty else { return }
    Task {
      for candidate in candidates {
        guard
          (try? await AppleSameDayMatcher().isSameOccasion(
            series.title, kind: value.label, candidate: candidate.title)) == true,
          classifications[candidate.id] == nil
        else { continue }
        perform {
          try store.setClassification(
            value, seriesID: candidate.id, title: candidate.title, at: AppClock.now)
        }
        setToReview(classificationsToReview.union([candidate.id]))
        changed()
      }
    }
  }

  private static let toReviewKey = "onboarding.classificationsToReview"
  private static let prefilledKey = "onboarding.prefilled"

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
    let appLists = appListIDs
    let lists = bridge.reminderLists().filter { !appLists.contains($0.id) }
    let names = lists.displayNames
    return lists.map { list in
      let open = entries.filter { $0.listID == list.id && !$0.isCompleted }.count
      let outcome: String
      let becomes =
        open == 1
        ? "1 reminder becomes \(asNext ? "a next action" : "an inbox item")"
        : "\(open) reminders become \(asNext ? "next actions" : "inbox items")"
      let choice = choices[list.id] ?? .notUsed
      // Fixed roles are named as in Settings › Lists.
      let role = Self.listKeys[choice].map(SpecialLists.title(forKey:)) ?? ""
      switch choice {
      case .notUsed where saved[list.id] != nil:
        outcome = "Role removed; its tasks stay, new reminders here are no longer imported"
      case .notUsed: outcome = "Not used: never read or written"
      case .area(let id):
        let name = areas.first { $0.id == id }?.name ?? "area"
        outcome = "Area \(name); \(becomes)"
      case .project(let id):
        let name = projects.first { $0.id == id }?.name ?? "project"
        outcome = "Project \"\(name)\"; \(becomes)"
      case .newProject(let name, _):
        outcome = "New project \"\(name)\"; \(becomes)"
      case .someday, .somedayProjects, .waiting:
        outcome = "\(role) list; \(open) \(open == 1 ? "item" : "items")"
      case .rituals:
        outcome = "\(role) list (not imported)"
      }
      return ListPreview(
        id: list.id, title: names[list.id] ?? list.title, open: open, outcome: outcome)
    }
  }

  /// Takes a snapshot of every reminder, records the mapping, then syncs. Reminders are not moved
  /// or edited: lists keep their contents and gain a role, which only says where tasks are read
  /// from. New tasks go into the app's own lists (`TaskService.appList`, plan section 6).
  func applyOnboarding(_ choices: [String: ListChoice], asNext: Bool) async -> String {
    let now = AppClock.now
    do {
      let snapshot = await bridge.snapshot(reason: "onboarding apply", at: now)
      let url = try sync.snapshots.write(snapshot)
      let saved = savedListChoices
      let nextLists: Set<String> =
        asNext
        ? Set(
          choices.compactMap { listID, choice in
            switch choice {
            case .area, .project, .newProject: listID
            default: nil
            }
          }) : []
      // Roles are saved while no sync runs, so no pass reads half of them (SyncService.syncNow).
      let report = try await sync.syncNow(now: now, importAsNext: nextLists) { @MainActor in
        try self.saveRoles(choices, saved: saved, at: now)
      }
      changed()
      let imported = report?.result.imported.count ?? 0
      return
        "Snapshot saved (\(url.lastPathComponent)). Imported \(imported) \(imported == 1 ? "reminder" : "reminders")."
    } catch {
      return "Onboarding failed: \(error)"
    }
  }

  /// Gives each list its chosen role, replacing the role it had (`saved`).
  private func saveRoles(
    _ choices: [String: ListChoice], saved: [String: ListChoice], at now: Date
  ) throws {
    for (listID, choice) in choices {
      // A changed choice replaces the list's old role, including "Not used" on a mapped list.
      if let old = saved[listID], old != choice { try clearRole(old, of: listID, at: now) }
      switch choice {
      case .notUsed: break
      case .area(let id):
        guard var area = areas.first(where: { $0.id == id }) else { continue }
        area.reminderListID = listID
        try store.save(area, at: now)
      case .project(let id):
        guard var project = projects.first(where: { $0.id == id }) else { continue }
        if project.reminderListID != listID {
          project.reminderListID = listID
          try store.save(project, at: now)
        }
      case .newProject(let name, let areaID):
        // Applying twice must not create a second project for the same list.
        if projects.contains(where: { $0.reminderListID == listID }) {
          continue
        }
        try store.save(
          ProjectRecord(
            Project(name: name, areaID: areaID, share: settings.newProjectShare),
            reminderListID: listID, at: now),
          at: now)
      case .someday: UserDefaults.app.set(listID, forKey: "list.someday")
      case .somedayProjects: UserDefaults.app.set(listID, forKey: "list.somedayProjects")
      case .waiting: UserDefaults.app.set(listID, forKey: "list.waiting")
      case .rituals: UserDefaults.app.set(listID, forKey: "list.rituals")
      }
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
      if UserDefaults.app.string(forKey: key) == listID {
        UserDefaults.app.removeObject(forKey: key)
      }
    case .notUsed, .newProject: break
    }
  }

  static let listKeys: [ListChoice: String] = [
    .someday: "list.someday", .somedayProjects: "list.somedayProjects", .waiting: "list.waiting",
    .rituals: "list.rituals",
  ]
}
