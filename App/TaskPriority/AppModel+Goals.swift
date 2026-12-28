import Foundation
import TaskPriorityCore
import TaskPriorityGuide
import TaskPriorityStore

/// Goals (C41): kept in SQLite only. They act through the reviews; the Now engine ignores them.
extension AppModel {
  var goals: [GoalRecord] {
    _ = revision
    return (try? store.goals()) ?? []
  }

  /// Every check-in, newest first.
  var checkIns: [GoalCheckIn] {
    _ = revision
    return (try? store.checkIns()) ?? []
  }

  func latestCheckIn(_ goalID: UUID) -> GoalCheckIn? {
    checkIns.first { $0.goalID == goalID }
  }

  func projects(serving goalID: UUID) -> [ProjectRecord] {
    projects.filter { $0.goalId == goalID }
  }

  /// Minutes logged this week on the projects serving `goalID`.
  func minutesThisWeek(_ goalID: UUID, at now: Date) -> Int {
    guard let week = Calendar.current.dateInterval(of: .weekOfYear, for: now),
      let minutes = try? store.minutesWorked(since: week.start)
    else { return 0 }
    return projects(serving: goalID).reduce(0) { $0 + (minutes[$1.id] ?? 0) }
  }

  /// When a project serving `goalID` was last worked on.
  func lastWorked(_ goalID: UUID) -> Date? {
    guard let last = try? store.lastWorked() else { return nil }
    return projects(serving: goalID).compactMap { last[$0.id] }.max()
  }

  /// Saves `goal` and makes `serving` the exact set of projects that serve it (a project serves
  /// at most one goal, so linking here unlinks it from any other).
  func saveGoal(_ goal: Goal, serving: Set<UUID>) {
    let now = AppClock.now
    perform {
      var record = try store.goals().first { $0.id == goal.id } ?? GoalRecord(goal, at: now)
      record.apply(goal)
      try store.save(record, at: now)
      for var project in try store.projects() {
        let serves = serving.contains(project.id)
        if serves, project.goalId != goal.id {
          project.goalId = goal.id
          try store.save(project, at: now)
        } else if !serves, project.goalId == goal.id {
          project.goalId = nil
          try store.save(project, at: now)
        }
      }
    }
  }

  /// Marks a goal achieved or dropped, or active again.
  /// Closing a goal unlinks its projects, unless `keepingLinks`: the Annual Review keeps them
  /// while its answers can still change and unlinks them when it finishes.
  func setGoalStatus(_ goal: Goal, _ status: Goal.Status, keepingLinks: Bool = false) {
    var copy = goal
    copy.status = status
    copy.closedAt = status == .active ? nil : AppClock.now
    // A closed goal lets go of its projects, so they show as serving no goal and can be linked
    // to another. Making it active again doesn't link them back.
    let serving =
      status == .active || keepingLinks ? Set(projects(serving: goal.id).map(\.id)) : []
    saveGoal(copy, serving: serving)
    if status != .active, lastError == nil {
      guideReact(
        .goalClosed(id: goal.id.uuidString, name: goal.name, achieved: status == .achieved))
    }
  }

  /// Unlinks the projects of every achieved or dropped goal, as Finish review does.
  func unlinkClosedGoals() {
    for goal in goals.map(\.goal)
    where goal.status != .active && !projects(serving: goal.id).isEmpty {
      saveGoal(goal, serving: [])
    }
  }

  func setGoal(_ goalID: UUID?, for project: ProjectRecord) {
    var copy = project
    copy.goalId = goalID
    saveProject(copy)
  }

  func checkIn(_ goalID: UUID, _ rating: GoalCheckIn.Rating, note: String) {
    perform {
      try store.record(GoalCheckIn(goalID: goalID, rating: rating, note: note, at: AppClock.now))
    }
    if lastError == nil, let name = goals.first(where: { $0.id == goalID })?.name {
      guideReact(.goalCheckedIn(name: name, rating: rating))
    }
  }

  /// The horizon a target year suggests today, given the Annual Review date.
  func suggestedHorizon(targetYear: Int, at now: Date = AppClock.now) -> Goal.Horizon {
    .suggested(targetYear: targetYear, now: now, review: settings.annualReview, calendar: .current)
  }

  // MARK: Onboarding links

  /// A project onboarding can link to a goal: one that exists, or one a list mapping will create.
  /// A draft project is keyed by its list and name, so a changed mapping never inherits its link.
  enum LinkKey: Hashable {
    case project(UUID)
    case newProject(listID: String, name: String)
  }

  struct LinkCandidate: Identifiable {
    var key: LinkKey
    var name: String
    var areaID: UUID
    var isNew: Bool
    /// The goal it serves now.
    var current: UUID?
    var id: LinkKey { key }
  }

  /// Projects from the list choices, then the other active projects, by name.
  func linkCandidates(_ choices: [String: ListChoice]) -> [LinkCandidate] {
    var result: [LinkCandidate] = []
    var seen = Set<UUID>()
    func add(_ project: ProjectRecord) {
      guard project.status != .done, seen.insert(project.id).inserted else { return }
      result.append(
        LinkCandidate(
          key: .project(project.id), name: project.name, areaID: project.areaId, isNew: false,
          current: project.goalId))
    }
    for (listID, choice) in choices {
      switch choice {
      case .project(let id):
        if let project = projects.first(where: { $0.id == id }) { add(project) }
      case .newProject(let name, let areaID):
        // Applied before: the project exists already.
        if let project = projects.first(where: { $0.reminderListID == listID }) {
          add(project)
        } else {
          result.append(
            LinkCandidate(
              key: .newProject(listID: listID, name: name), name: name, areaID: areaID,
              isNew: true, current: nil))
        }
      default: break
      }
    }
    for project in projects where project.status == .active { add(project) }
    return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  /// Saves the links the owner chose, after Apply has created any new projects. Only links for
  /// projects still in `candidates` apply; a link the owner did not touch is never cleared.
  func applyGoalLinks(_ links: [LinkKey: UUID?], candidates: [LinkCandidate]) {
    let keys = Set(candidates.map(\.key))
    let now = AppClock.now
    perform {
      let all = try store.projects()
      for (key, goal) in links where keys.contains(key) {
        let found: ProjectRecord?
        switch key {
        case .project(let id): found = all.first { $0.id == id }
        case .newProject(let listID, let name):
          found = all.first { $0.reminderListID == listID && $0.name == name }
        }
        guard var project = found, project.goalId != goal else { continue }
        project.goalId = goal
        try store.save(project, at: now)
      }
    }
  }

  /// Active projects that serve no goal, for the Weekly Review's Goals step.
  var projectsWithoutGoal: [ProjectRecord] {
    let active = Set(goals.filter { $0.status == .active }.map(\.id))
    return projects.filter { $0.status == .active && !($0.goalId.map(active.contains) ?? false) }
  }
}

extension Goal.Horizon {
  var title: String {
    switch self {
    case .thisYear: "This year"
    case .nextTwoYears: "Next two years"
    case .longTerm: "Long term"
    }
  }

  var symbol: String {
    switch self {
    case .thisYear: "flag.fill"
    case .nextTwoYears: "map.fill"
    case .longTerm: "mountain.2.fill"
    }
  }
}

extension GoalCheckIn.Rating {
  var title: String {
    switch self {
    case .onTrack: "On track"
    case .slow: "Slow"
    case .stuck: "Stuck"
    }
  }

  var symbol: String {
    switch self {
    case .onTrack: "checkmark.circle.fill"
    case .slow: "tortoise.fill"
    case .stuck: "exclamationmark.octagon.fill"
    }
  }
}
