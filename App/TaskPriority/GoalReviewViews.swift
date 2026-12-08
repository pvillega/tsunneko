import SwiftUI
import TaskPriorityCore
import TaskPriorityStore

/// The Weekly Review's Goals step (G6, G7): a recorded check-in per near-term goal, long-term
/// goals listed, and active projects that serve no goal shown once, without a warning.
struct WeeklyGoalsStep: View {
  let model: AppModel
  @State private var notes: [UUID: String] = [:]

  var body: some View {
    let now = Date()
    let active = model.goals.map(\.goal).filter { $0.status == .active }
    // This year first, then the next two years.
    let near = active.filter(\.isNearTerm).sorted {
      $0.horizon == .thisYear && $1.horizon != .thisYear
    }
    let long = active.filter { !$0.isNearTerm }
    if active.isEmpty {
      RitualSection("Goals") {
        Text(
          "No goals yet. Add one in the main window's Goals tab when you know what your projects are for."
        )
        .foregroundStyle(.secondary)
      }
    }
    ForEach(near) { goal in
      RitualSection("\(goal.horizon.title): \(goal.name)") {
        checkInRow(goal, now: now)
      }
    }
    if !long.isEmpty {
      RitualSection("Long term (no check-in)") {
        ForEach(long) { goal in
          HStack {
            Text(goal.name)
            Spacer()
            Text(servingText(goal)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
          }
        }
      }
    }
    RitualSection("Active projects that serve no goal") {
      let unlinked = model.projectsWithoutGoal
      if unlinked.isEmpty {
        Text("Every active project serves a goal.").foregroundStyle(.secondary)
      }
      if !unlinked.isEmpty {
        Text("Upkeep is fine here. A new enthusiasm may be worth a second look.")
          .font(.caption).foregroundStyle(.secondary)
      }
      ForEach(unlinked, id: \.id) { project in
        HStack {
          Text(project.name)
          Spacer()
          GoalPicker(model: model, project: project)
        }
      }
    }
  }

  @ViewBuilder func checkInRow(_ goal: Goal, now: Date) -> some View {
    let serving = model.projects(serving: goal.id)
    let activeProjects = serving.filter { $0.status == .active }
    let someday = serving.filter { $0.status == .someday }
    if !goal.doneWhen.isEmpty {
      Text("Done when: \(goal.doneWhen)").font(.callout).foregroundStyle(.secondary)
    }
    if activeProjects.isEmpty {
      Text("No active project serves it.").foregroundStyle(.orange)
      ForEach(someday, id: \.id) { project in
        HStack {
          Text(project.name)
          Text("Someday").font(.caption).foregroundStyle(.secondary)
          Spacer()
          Button("Activate") {
            var copy = project
            copy.status = .active
            model.saveProject(copy)
          }
          .controlSize(.small)
        }
      }
    } else {
      HStack {
        Text(activeProjects.map(\.name).joined(separator: ", ")).lineLimit(1)
        Spacer()
        Text("\(compactDuration(model.minutesThisWeek(goal.id, at: now))) this week")
          .font(.number(12, weight: .semibold)).foregroundStyle(.secondary)
      }
      Text(
        model.lastWorked(goal.id).map {
          "Last worked \($0.formatted(.relative(presentation: .named)))"
        } ?? "Not worked on yet"
      )
      .font(.caption).foregroundStyle(.secondary)
    }
    let recent = model.latestCheckIn(goal.id).flatMap {
      now.timeIntervalSince($0.at) < 6 * 86400 ? $0 : nil
    }
    HStack {
      TextField(
        "Note (optional)",
        text: Binding(get: { notes[goal.id] ?? "" }, set: { notes[goal.id] = $0 })
      )
      .textFieldStyle(.roundedBorder)
      ForEach(GoalCheckIn.Rating.allCases, id: \.self) { rating in
        Button {
          model.checkIn(goal.id, rating, note: notes[goal.id] ?? "")
        } label: {
          Label(rating.title, systemImage: rating.symbol)
        }
        .buttonStyle(.bordered)
        .tint(recent?.rating == rating ? .accentColor : nil)
      }
    }
    .buttonBorderShape(.capsule)
    .controlSize(.small)
    if let recent {
      Text("Checked in: \(recent.rating.title)").font(.caption).foregroundStyle(.secondary)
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
  /// Goals the owner chose to keep in Look back, so their row shows the choice.
  @State private var kept: Set<UUID> = []

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label("Annual Review", systemImage: "sparkles").font(.title.weight(.bold))
        Spacer()
        Text("\(step.rawValue + 1) of \(Step.allCases.count): \(step.title)")
          .foregroundStyle(.secondary)
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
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
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      if editing == nil {
        HStack {
          if step != .lookBack {
            Button("Back") { step = Step(rawValue: step.rawValue - 1)! }
          }
          Spacer()
          if step == .limits {
            Button("Finish review") { model.finishRitual(.annualReview, outcome: .done) }
              .buttonStyle(.borderedProminent)
          } else {
            Button("Next") { step = Step(rawValue: step.rawValue + 1)! }
              .buttonStyle(.borderedProminent)
          }
        }
        .buttonBorderShape(.capsule)
      }
    }
  }

  var goals: [Goal] { model.goals.map(\.goal) }

  @ViewBuilder var lookBack: some View {
    let since =
      ((try? model.store.lastActed(.annualReview)) ?? nil)
      ?? Calendar.current.date(byAdding: .year, value: -1, to: Date())!
    let closed = goals.filter { $0.status != .active && ($0.closedAt ?? .distantPast) >= since }
    RitualSection("Closed since the last review") {
      if closed.isEmpty { Text("None.").foregroundStyle(.secondary) }
      ForEach(closed) { goal in
        Label(
          goal.name, systemImage: goal.status == .achieved ? "checkmark.seal.fill" : "xmark.circle"
        )
        .foregroundStyle(goal.status == .achieved ? .green : .secondary)
      }
    }
    RitualSection("Active goals: achieved, keep or drop?") {
      let active = goals.filter { $0.status == .active }
      if active.isEmpty { Text("No active goals.").foregroundStyle(.secondary) }
      if !active.isEmpty {
        Text("Dropping a goal you no longer want is a good outcome too.")
          .font(.caption).foregroundStyle(.secondary)
      }
      ForEach(active) { goal in
        HStack {
          VStack(alignment: .leading) {
            Text(goal.name)
            Text(goal.horizon.title).font(.caption).foregroundStyle(.secondary)
          }
          Spacer()
          Button("Achieved") { model.setGoalStatus(goal, .achieved) }
          Button("Keep") { kept.insert(goal.id) }
            .tint(kept.contains(goal.id) ? .accentColor : nil)
          Button("Drop") { model.setGoalStatus(goal, .dropped) }
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
      }
    }
  }

  @ViewBuilder var reclassify: some View {
    let items = goalReclassifications(
      goals, now: Date(), review: model.settings.annualReview, calendar: .current)
    RitualSection("Horizons") {
      if items.isEmpty { Text("Every goal is in the right horizon.").foregroundStyle(.secondary) }
      ForEach(items, id: \.goal.id) { item in
        HStack {
          VStack(alignment: .leading) {
            Text(item.goal.name)
            if let suggested = item.suggested, let year = item.goal.targetYear {
              Text("Target \(String(year)) now fits \(suggested.title)")
                .font(.caption).foregroundStyle(.secondary)
            } else {
              Text("This year, no target year: does it still belong here?")
                .font(.caption).foregroundStyle(.secondary)
            }
          }
          Spacer()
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
        .buttonBorderShape(.capsule).controlSize(.small)
      }
    }
  }

  @ViewBuilder var newGoals: some View {
    RitualSection("Your goals") {
      let active = goals.filter { $0.status == .active }
      ForEach(Goal.Horizon.allCases, id: \.self) { horizon in
        let inHorizon = active.filter { $0.horizon == horizon }
        if !inHorizon.isEmpty {
          Text(horizon.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
          ForEach(inHorizon) { goal in
            HStack {
              Text(goal.name)
              Spacer()
              Button("Edit…") { editing = goal }.controlSize(.small)
            }
          }
        }
      }
      Button("Add goal…") {
        let area = model.areas.first { $0.kind == .personal } ?? model.areas.first
        if let area { editing = Goal(name: "", areaID: area.id, horizon: .thisYear) }
      }
      .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.small)
      .disabled(model.areas.isEmpty)
      Text("For each new goal, write why it matters to you, not to someone else.")
        .font(.caption).foregroundStyle(.secondary)
    }
  }

  @ViewBuilder var limits: some View {
    RitualSection("Goals per area") {
      let warnings = model.warnings(at: Date()).filter {
        if case .goals = $0 { return true }
        return false
      }
      if warnings.isEmpty { Text("Within your limits.").foregroundStyle(.secondary) }
      ForEach(warnings, id: \.self) {
        Label(model.describe($0), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
      }
      Text("Long term goals do not count. Change the limit in Settings › Limits.")
        .font(.caption).foregroundStyle(.secondary)
    }
  }

  func move(_ goal: Goal, to horizon: Goal.Horizon) {
    var copy = goal
    copy.horizon = horizon
    model.saveGoal(copy, serving: Set(model.projects(serving: goal.id).map(\.id)))
  }
}
