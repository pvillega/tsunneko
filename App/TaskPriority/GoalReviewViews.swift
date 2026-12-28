import SwiftUI
import TaskPriorityCore
import TaskPriorityStore

/// The Weekly Review's Goals step (G6, G7): a recorded check-in per near-term goal, long-term
/// goals listed, and active projects that serve no goal shown once, without a warning.
struct WeeklyGoalsStep: View {
  let model: AppModel
  @State private var notes: [UUID: String] = [:]

  var body: some View {
    let now = AppClock.now
    let active = model.goals.map(\.goal).filter { $0.status == .active }
    let near = active.filter(\.isNearTerm)
    let long = active.filter { !$0.isNearTerm }
    if active.isEmpty {
      RitualSection("Goals", systemImage: "flag") {
        Text(
          "No goals yet. Add one in the main window's Goals tab when you know what your projects are for."
        )
        .foregroundStyle(.secondary)
      }
    }
    ForEach([Goal.Horizon.thisYear, .nextTwoYears], id: \.self) { horizon in
      let inHorizon = near.filter { $0.horizon == horizon }
      if !inHorizon.isEmpty {
        RitualSection(horizon.title, systemImage: horizon.symbol, tint: .accentColor) {
          ForEach(inHorizon) { checkInRow($0, now: now) }
        }
      }
    }
    if !long.isEmpty {
      RitualSection(
        "Long term (no check-in)", systemImage: Goal.Horizon.longTerm.symbol, tint: .accentColor
      ) {
        ForEach(long) { goal in
          RitualRow(title: Text(goal.name), detail: Text(servingText(goal))) {
            AreaTile(model: model, areaID: goal.areaID)
          }
        }
      }
    }
    RitualSection("Active projects that serve no goal", systemImage: "folder") {
      let unlinked = model.projectsWithoutGoal
      if unlinked.isEmpty {
        Text("Every active project serves a goal.").foregroundStyle(.secondary)
      } else {
        Text("Upkeep is fine here. A new enthusiasm may be worth a second look.").helperText()
      }
      ForEach(unlinked, id: \.id) { project in
        RitualRow(title: Text(project.name)) {
          AreaTile(model: model, areaID: project.areaId)
        } trailing: {
          GoalPicker(model: model, project: project)
        }
      }
    }
  }

  @ViewBuilder func checkInRow(_ goal: Goal, now: Date) -> some View {
    let serving = model.projects(serving: goal.id)
    let activeProjects = serving.filter { $0.status == .active }
    let someday = serving.filter { $0.status == .someday }
    let recent = model.latestCheckIn(goal.id).flatMap {
      now.timeIntervalSince($0.at) < 6 * 86400 ? $0 : nil
    }
    RitualRow(
      title: Text(goal.name).font(.headline),
      detail: goal.doneWhen.isEmpty ? nil : Text("Done when: \(goal.doneWhen)")
    ) {
      AreaTile(model: model, areaID: goal.areaID)
    } trailing: {
      if let recent { CheckInChip(rating: recent.rating) }
    }
    if activeProjects.isEmpty {
      Label("No active project serves it.", systemImage: "exclamationmark.triangle")
        .foregroundStyle(.orange)
      ForEach(someday, id: \.id) { project in
        RitualRow(title: Text(project.name), detail: Text("Someday")) {
          TaskIcon(systemName: "folder", color: .secondary)
        } trailing: {
          Button("Activate") {
            var copy = project
            copy.status = .active
            model.saveProject(copy)
          }
        }
      }
    } else {
      RitualRow(
        title: Text(activeProjects.map(\.name).joined(separator: ", ")),
        detail: Text(lastWorked(model.lastWorked(goal.id)))
      ) {
        TaskIcon(systemName: "folder", color: .secondary)
      } trailing: {
        BigNumber(minutes: model.minutesThisWeek(goal.id, at: now), color: .primary, size: 20)
        Text("this week").font(.caption).foregroundStyle(.secondary)
      }
    }
    HStack {
      TextField(
        "Note (optional)",
        text: Binding(get: { notes[goal.id] ?? "" }, set: { notes[goal.id] = $0 })
      )
      .textFieldStyle(.roundedBorder)
      ChoicePicker(
        options: GoalCheckIn.Rating.allCases.map { ($0, LocalizedStringKey($0.title)) },
        selection: recent?.rating
      ) { rating in
        model.checkIn(goal.id, rating, note: notes[goal.id] ?? "")
      }
    }
  }

  func servingText(_ goal: Goal) -> String {
    let names = model.projects(serving: goal.id).map(\.name)
    return names.isEmpty ? "No project yet" : names.joined(separator: ", ")
  }
}

/// The Annual Review (G10): look back, reclassify horizons, add goals, check the goals limit.
struct AnnualReviewView: View {
  enum Step: Int, CaseIterable {
    case lookBack, reclassify, newGoals, limits
    var title: String {
      switch self {
      case .lookBack: "Look back"
      case .reclassify: "Reclassify"
      case .newGoals: "New goals"
      case .limits: "Limits"
      }
    }
  }

  let model: AppModel
  @State private var step = Step.lookBack
  @State private var editing: Goal?
  /// The answer given to each goal in Look back this session, so its row stays and shows it.
  @State private var decided: [UUID: Goal.Status] = [:]

  var body: some View {
    ReviewScaffold(
      title: "Annual Review", systemImage: Ritual.Kind.annualReview.symbol, step: $step,
      stepTitle: step.title, showsButtons: editing == nil, finish: finish
    ) {
      if let goal = editing {
        GoalEditor(model: model, goal: goal) { editing = nil }
      } else {
        switch step {
        case .lookBack: lookBack
        case .reclassify: reclassify
        case .newGoals: newGoals
        case .limits: limits
        }
      }
    }
  }

  /// Answers here keep the goal's projects linked, since they can still change; finishing the
  /// review unlinks the projects of every goal that is closed now.
  func finish() {
    model.unlinkClosedGoals()
    model.finishRitual(.annualReview, outcome: .done)
  }

  var goals: [Goal] { model.goals.map(\.goal) }

  @ViewBuilder var lookBack: some View {
    ReviewStats(model: model, period: .year)
    let since =
      ((try? model.store.lastActed(.annualReview)) ?? nil)
      ?? Calendar.current.date(byAdding: .year, value: -1, to: AppClock.now)!
    let closed = goals.filter {
      $0.status != .active && decided[$0.id] == nil && ($0.closedAt ?? .distantPast) >= since
    }
    RitualSection("Closed since the last review", systemImage: "checkmark.seal", tint: .green) {
      if closed.isEmpty { Text("None.").foregroundStyle(.secondary) }
      ForEach(closed) { goal in
        RitualRow(
          title: Text(goal.name),
          detail: Text(goal.closedAt?.formatted(date: .abbreviated, time: .omitted) ?? "")
        ) {
          TaskIcon(
            systemName: goal.status == .achieved ? "checkmark.seal.fill" : "xmark.circle",
            color: goal.status == .achieved ? .green : .secondary)
        }
      }
    }
    // Goals answered here stay in this list, so the choice can be seen and changed.
    let reviewing = goals.filter { $0.status == .active || decided[$0.id] != nil }
    RitualSection("Active goals: achieved, keep or drop?", systemImage: "flag") {
      if reviewing.isEmpty {
        Text("No active goals.").foregroundStyle(.secondary)
      } else {
        Text("Dropping a goal you no longer want is a good outcome too.").helperText()
      }
      ForEach(reviewing) { goal in
        RitualRow(title: Text(goal.name), detail: Text(goal.horizon.title)) {
          AreaTile(model: model, areaID: goal.areaID)
        } trailing: {
          ChoicePicker(
            options: [(.achieved, "Achieved"), (.active, "Keep"), (.dropped, "Drop")],
            selection: decided[goal.id]
          ) { choice in
            decided[goal.id] = choice
            if goal.status != choice { model.setGoalStatus(goal, choice, keepingLinks: true) }
          }
        }
      }
    }
  }

  @ViewBuilder var reclassify: some View {
    let items = goalReclassifications(
      goals, now: AppClock.now, review: model.settings.annualReview, calendar: .current)
    RitualSection("Horizons", systemImage: "arrow.left.arrow.right") {
      if items.isEmpty { Text("Every goal is in the right horizon.").foregroundStyle(.secondary) }
      ForEach(items, id: \.goal.id) { item in
        RitualRow(
          title: Text(item.goal.name),
          detail: item.suggested.flatMap { suggested in
            item.goal.targetYear.map {
              Text("Target \(String($0)) now fits \(suggested.title)")
            }
          } ?? Text("This year, no target year: does it still belong here?")
        ) {
          AreaTile(model: model, areaID: item.goal.areaID)
        } trailing: {
          if let suggested = item.suggested {
            Button("Move to \(suggested.title)") { move(item.goal, to: suggested) }
              .buttonStyle(.borderedProminent)
          } else {
            Menu("Move to…") {
              ForEach(Goal.Horizon.allCases.filter { $0 != .thisYear }, id: \.self) { horizon in
                Button(horizon.title) { move(item.goal, to: horizon) }
              }
            }
            .fixedSize()
            Button("Edit…") { editing = item.goal }
          }
        }
      }
    }
  }

  @ViewBuilder var newGoals: some View {
    let active = goals.filter { $0.status == .active }
    ForEach(Goal.Horizon.allCases, id: \.self) { horizon in
      let inHorizon = active.filter { $0.horizon == horizon }
      if !inHorizon.isEmpty {
        RitualSection(horizon.title, systemImage: horizon.symbol, tint: .accentColor) {
          ForEach(inHorizon) { goal in
            RitualRow(title: Text(goal.name), detail: Text(servingText(goal))) {
              AreaTile(model: model, areaID: goal.areaID)
            } trailing: {
              Button("Edit…") { editing = goal }
            }
          }
        }
      }
    }
    HStack {
      Text("For each new goal, write why it matters to you, not to someone else.").helperText()
      Spacer()
      Button("Add goal…") {
        let area = model.areas.first { $0.kind == .personal } ?? model.areas.first
        if let area { editing = Goal(name: "", areaID: area.id, horizon: .thisYear) }
      }
      .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
      .disabled(model.areas.isEmpty)
    }
    .padding(.horizontal, 4)
  }

  @ViewBuilder var limits: some View {
    RitualSection("Goals per area", systemImage: "gauge.with.dots.needle.67percent") {
      let warnings = model.warnings(at: AppClock.now).filter {
        if case .goals = $0 { return true }
        return false
      }
      if warnings.isEmpty {
        Label("Within your limits.", systemImage: "checkmark.circle").foregroundStyle(.green)
      }
      ForEach(warnings, id: \.self) {
        Label(model.describe($0), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
      }
      Text("Long term goals do not count. Change the limit in Settings › Limits.").helperText()
    }
  }

  func servingText(_ goal: Goal) -> String {
    let names = model.projects(serving: goal.id).map(\.name)
    return names.isEmpty ? "No project yet" : names.joined(separator: ", ")
  }

  func move(_ goal: Goal, to horizon: Goal.Horizon) {
    var copy = goal
    copy.horizon = horizon
    model.saveGoal(copy, serving: Set(model.projects(serving: goal.id).map(\.id)))
  }
}
