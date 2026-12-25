import Foundation
import TaskPriorityCore
import TaskPriorityGuide
import TaskPriorityStore

/// Rituals (C11, C12, Q18): banners that expire, the flows behind them, and the Rituals list.
extension AppModel {
  struct DueRitual: Identifiable, Equatable {
    var ritual: Ritual
    var trigger: Date
    var id: String { ritual.kind.rawValue }
  }

  /// Rituals whose banner shows now: from the trigger until done, skipped or expired.
  func dueRituals(at now: Date) -> [DueRitual] {
    _ = revision
    return settings.rituals.compactMap { ritual in
      let lastActed = try? store.lastActed(ritual.kind)
      return ritual.dueTrigger(now: now, lastActed: lastActed ?? nil, calendar: .current)
        .map { DueRitual(ritual: ritual, trigger: $0) }
    }
  }

  func startRitual(_ kind: Ritual.Kind) {
    activeRitual = kind
  }

  /// Logs the ritual and, when the Rituals list exists, completes its reminder so the next
  /// occurrence becomes the one Reminders notifies about.
  func finishRitual(_ kind: Ritual.Kind, outcome: RitualLogRecord.Outcome) {
    let now = AppClock.now
    let trigger =
      settings.rituals.first { $0.kind == kind }?.lastTrigger(before: now, calendar: .current)
      ?? now
    perform { try store.logRitual(kind, trigger: trigger, outcome: outcome, at: now) }
    if let listID = UserDefaults.app.string(forKey: "list.rituals") {
      let title = Self.ritualTitles[kind]!
      Task {
        let open = await bridge.reminderEntries(listIDs: [listID])
          // Only occurrences already due: one checked off in Reminders has moved on to the next
          // date, and completing that would skip its notification.
          .filter { $0.title == title && !$0.isCompleted && ($0.due?.date ?? .distantPast) <= now }
        for entry in open { try? bridge.setCompleted(id: entry.id, true) }
      }
    }
    if activeRitual == kind { activeRitual = nil }
    guideReact(.ritualFinished(kind, skipped: outcome == .skipped))
  }

  /// The order rituals are listed in everywhere: the day's two, the week's, then the year's.
  static let ritualKinds: [Ritual.Kind] = [.dailyPlanning, .shutdown, .weeklyReview, .annualReview]

  static let ritualTitles: [Ritual.Kind: String] = [
    .dailyPlanning: "Daily planning", .shutdown: "Shutdown", .weeklyReview: "Weekly Review",
    .annualReview: "Annual Review",
  ]

  /// Creates the "Rituals" list with one recurring reminder per ritual, so Reminders sends the
  /// notifications (C24, Q18). Run from Settings; the app has no notifications of its own.
  func createRitualReminders() {
    perform {
      let listID: String
      // A list deleted in Reminders is created again rather than failing every time.
      if let existing = UserDefaults.app.string(forKey: "list.rituals"),
        bridge.reminderLists().contains(where: { $0.id == existing })
      {
        listID = existing
      } else {
        listID = try bridge.createList(title: "Rituals")
        UserDefaults.app.set(listID, forKey: "list.rituals")
      }
      // Reminders gets weekly rituals only; the bridge has no yearly repeat yet.
      for ritual in settings.rituals where ritual.yearly == nil {
        try bridge.createRecurringReminder(
          title: Self.ritualTitles[ritual.kind]!, listID: listID, weekdays: ritual.weekdays,
          minute: ritual.minute, now: AppClock.now)
      }
    }
  }

  // MARK: Data for the flows

  var waitingFor: [TaskRecord] {
    _ = revision
    return ((try? store.tasks(statuses: [.waiting])) ?? []).filter { $0.orphanedAt == nil }
  }

  var someday: [TaskRecord] {
    _ = revision
    return ((try? store.tasks(statuses: [.someday])) ?? []).filter { $0.orphanedAt == nil }
  }

  var orphans: [TaskRecord] {
    _ = revision
    return ((try? store.tasks()) ?? []).filter {
      $0.orphanedAt != nil && $0.status != .done && $0.status != .dropped
    }
  }

  var nextActions: [TaskRecord] {
    _ = revision
    return ((try? store.tasks(statuses: [.next])) ?? []).filter { $0.orphanedAt == nil }
  }

  /// Active projects with no next action: every project needs one (Weekly Review, get current).
  var projectsWithoutNextAction: [ProjectRecord] {
    let next = Set(nextActions.compactMap(\.projectId))
    return projects.filter { $0.status == .active && !next.contains($0.id) }
  }

  func doneToday(at now: Date) -> [TaskRecord] {
    _ = revision
    let start = Calendar.current.startOfDay(for: now)
    let undone = (try? store.undoneHistoryIDs()) ?? []
    let ids = ((try? store.history(since: start)) ?? [])
      .filter { $0.kind == .done && !undone.contains($0.id) }.compactMap(\.taskId)
    return ids.compactMap { record($0) }
  }

  /// Saves an FVP order as plan ranks (Q12). Tasks not in `order` keep their rank after these.
  func applyPlan(_ order: [UUID]) {
    perform {
      for (index, id) in order.enumerated() {
        guard var record = try store.task(id: id) else { continue }
        record.planRank = index + 1
        try store.save(record, at: AppClock.now)
      }
    }
  }

  func capacityThisWeek(at now: Date) -> Capacity? {
    guard let context = try? engineContext(now: now),
      let week = Calendar.current.dateInterval(of: .weekOfYear, for: now)
    else { return nil }
    return context.capacity(week: week, planned: context.tasks.filter { $0.status == .next })
  }

  func warnings(at now: Date, dailyPlanCount: Int = 0) -> [LimitWarning] {
    limitWarnings(
      areas: areas.map(\.area), projects: projects.map(\.project),
      goals: goals.map(\.goal),
      capacity: capacityThisWeek(at: now), dailyPlanCount: dailyPlanCount,
      limits: settings.limits.core)
  }

  func describe(_ warning: LimitWarning) -> String {
    switch warning {
    case .goals(let areaID, let count, let limit):
      let area = areas.first { $0.id == areaID }?.name ?? "an area"
      return "\(count) goals for this year and the next two in \(area); your limit is \(limit)."
    case .activeProjects(let kind, let count, let limit):
      return
        "\(count) active \(kind == .work ? "work" : "personal") projects; your limit is \(limit)."
    case .plannedHours(let load, _):
      // With no hours available this week, such as before any area has planned hours, the
      // load is infinite.
      guard load.isFinite else {
        return "This week has no hours available for planned work."
      }
      return "Planned work is \(Int(load * 100))% of this week's capacity."
    case .dailyPlan(let count, let limit):
      return "\(count) tasks in today's plan; your limit is \(limit)."
    }
  }
}
