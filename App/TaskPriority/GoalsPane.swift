import SwiftUI
import TaskPriorityCore
import TaskPriorityStore

/// The Goals tab (C41): active goals by horizon, each with why it matters, its latest check-in
/// and the projects that serve it. Achieved and dropped goals fold away at the bottom.
struct GoalsPane: View {
  let model: AppModel
  @State private var editing: Goal?
  @State private var showsClosed = false

  var body: some View {
    if let goal = editing {
      // The menu window is short, so the form scrolls like the list does.
      ScrollView {
        GoalEditor(model: model, goal: goal) { editing = nil }.padding(.trailing, 8)
      }
      .frame(minHeight: 280, maxHeight: 460)
    } else {
      list
    }
  }

  var list: some View {
    let goals = model.goals.map(\.goal)
    let active = goals.filter { $0.status == .active }
    let closed = goals.filter { $0.status != .active }
    return ScrollView {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text("What your projects are for").font(.callout).foregroundStyle(.secondary)
          Spacer()
          Button("Add goal…") { editing = newGoal() }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.small)
            .disabled(model.areas.isEmpty)
        }
        if active.isEmpty {
          Text(
            "No goals yet. A goal is an outcome you have committed to, with a horizon. Ideas you are not committed to belong in Someday."
          )
          .font(.callout).foregroundStyle(.secondary)
          .padding(12).frame(maxWidth: .infinity, alignment: .leading).group()
        }
        ForEach(Goal.Horizon.allCases, id: \.self) { horizon in
          let inHorizon = active.filter { $0.horizon == horizon }
          if !inHorizon.isEmpty {
            GroupHeader(title: horizon.title, systemImage: horizon.symbol, tint: .accentColor)
              .padding(.top, 4)
            ForEach(inHorizon) { goal in
              Button {
                editing = goal
              } label: {
                GoalCard(model: model, goal: goal)
              }
              .buttonStyle(.plain)
            }
          }
        }
        if !closed.isEmpty {
          DisclosureGroup("Achieved and dropped (\(closed.count))", isExpanded: $showsClosed) {
            VStack(spacing: 0) {
              ForEach(closed) { goal in
                HStack {
                  Image(
                    systemName: goal.status == .achieved
                      ? "checkmark.seal.fill" : "xmark.circle"
                  )
                  .foregroundStyle(goal.status == .achieved ? .green : .secondary)
                  Text(goal.name).lineLimit(1)
                  Spacer()
                  if let closedAt = goal.closedAt {
                    Text(closedAt.formatted(date: .abbreviated, time: .omitted))
                      .font(.caption).foregroundStyle(.secondary)
                  }
                }
                .padding(.vertical, 6).padding(.horizontal, 10)
                .contentShape(.rect)
                .onTapGesture { editing = goal }
              }
            }
            .group()
          }
          .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
          .padding(.top, 4)
        }
      }
    }
    .frame(minHeight: 280, maxHeight: 460)
  }

  func newGoal() -> Goal {
    let area = model.areas.first { $0.kind == .personal } ?? model.areas.first!
    return Goal(name: "", areaID: area.id, horizon: .thisYear)
  }
}

/// One goal as a glass card: name, area and target year, why, latest check-in, projects and
/// this week's hours on them.
struct GoalCard: View {
  let model: AppModel
  let goal: Goal

  var body: some View {
    let area = model.areas.first { $0.id == goal.areaID }
    let serving = model.projects(serving: goal.id)
    let minutes = model.minutesThisWeek(goal.id, at: model.clock)
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .top, spacing: 10) {
        SymbolTile(
          systemName: area?.kind.symbol ?? "flag.fill", color: area?.kind.tint ?? .blue, size: 26)
        VStack(alignment: .leading, spacing: 2) {
          Text(goal.name).font(.headline).lineLimit(2)
          HStack(spacing: 4) {
            Text(area?.name ?? "")
            if let year = goal.targetYear { Text("· by \(String(year))") }
          }
          .font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        if let checkIn = model.latestCheckIn(goal.id), goal.isNearTerm {
          CheckInChip(rating: checkIn.rating)
        }
      }
      if !goal.why.isEmpty {
        Text(goal.why).font(.callout).foregroundStyle(.secondary).lineLimit(2)
      }
      HStack(spacing: 6) {
        Image(systemName: "folder").foregroundStyle(.secondary)
        Text(
          serving.isEmpty
            ? "No project serves it yet" : serving.map(\.name).joined(separator: ", ")
        )
        .lineLimit(1)
        .foregroundStyle(serving.isEmpty ? .orange : .primary)
        Spacer()
        if !serving.isEmpty {
          Text("\(compactDuration(minutes)) this week").font(.number(11, weight: .semibold))
            .foregroundStyle(.secondary)
        }
      }
      .font(.caption)
    }
    .card(tint: area?.kind.tint ?? .accentColor)
  }
}

struct CheckInChip: View {
  let rating: GoalCheckIn.Rating

  var body: some View {
    Label(rating.title, systemImage: rating.symbol)
      .font(.caption2.weight(.semibold))
      .padding(.horizontal, 7).padding(.vertical, 3)
      .foregroundStyle(color)
      .background(color.opacity(0.14), in: Capsule())
  }

  var color: Color {
    switch rating {
    case .onTrack: .green
    case .slow: .orange
    case .stuck: .red
    }
  }
}

/// Adds or edits a goal. The one goal form, used by the Goals tab, the Weekly Review and the
/// Annual Review.
struct GoalEditor: View {
  let model: AppModel
  let onClose: () -> Void
  @State private var goal: Goal
  @State private var serving: Set<UUID>
  @State private var hasTarget: Bool
  private let isNew: Bool

  init(model: AppModel, goal: Goal, onClose: @escaping () -> Void) {
    self.model = model
    self.onClose = onClose
    _goal = State(initialValue: goal)
    _serving = State(initialValue: Set(model.projects(serving: goal.id).map(\.id)))
    _hasTarget = State(initialValue: goal.targetYear != nil)
    isNew = !model.goals.contains { $0.id == goal.id }
  }

  var body: some View {
    let year = Calendar.current.component(.year, from: Date())
    VStack(alignment: .leading, spacing: 10) {
      Text(isNew ? "New goal" : "Edit goal").font(.headline)
      Form {
        TextField("Goal", text: $goal.name, prompt: Text("Run a half marathon"))
        TextField("Done when", text: $goal.doneWhen, prompt: Text("I finish one under 2 hours"))
        TextField(
          "Why does this matter to you?", text: $goal.why, prompt: Text("Your own reason"),
          axis: .vertical
        )
        .lineLimit(1...3)
        TextField(
          "Obstacle (optional)", text: $goal.obstacle, prompt: Text("What could get in the way"))
        Picker("Area", selection: $goal.areaID) {
          ForEach(model.areas, id: \.id) { Text($0.name).tag($0.id) }
        }
        Toggle("Target year", isOn: $hasTarget)
          .onChange(of: hasTarget) { _, on in
            goal.targetYear = on ? (goal.targetYear ?? year) : nil
            suggestHorizon()
          }
        if hasTarget {
          Stepper(
            value: Binding(
              get: { goal.targetYear ?? year },
              set: {
                goal.targetYear = $0
                suggestHorizon()
              }), in: (year - 1)...(year + 30)
          ) {
            Text(String(goal.targetYear ?? year)).font(.number(13, weight: .semibold))
          }
        }
        Picker("Horizon", selection: $goal.horizon) {
          ForEach(Goal.Horizon.allCases, id: \.self) { Text($0.title).tag($0) }
        }
      }
      .formStyle(.grouped)
      .scrollDisabled(true)
      .frame(height: hasTarget ? 360 : 320)
      GroupHeader(title: "Projects that serve it", systemImage: "folder")
      VStack(spacing: 0) {
        let candidates = model.projects.filter { $0.status != .done }
        if candidates.isEmpty {
          Text("No projects yet.").foregroundStyle(.secondary).padding(8)
        }
        ForEach(candidates, id: \.id) { project in
          Toggle(isOn: binding(project.id)) {
            HStack {
              Text(project.name)
              if project.status == .someday {
                Text("Someday").font(.caption).foregroundStyle(.secondary)
              }
              if let other = project.goalId, other != goal.id,
                let name = model.goals.first(where: { $0.id == other })?.name
              {
                Text("serves \(name)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
              }
            }
          }
          .toggleStyle(.checkbox)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.vertical, 4).padding(.horizontal, 10)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .group()
      HStack {
        if !isNew {
          if goal.status == .active {
            Button("Achieved") {
              model.setGoalStatus(goal, .achieved)
              onClose()
            }
            Button("Drop") {
              model.setGoalStatus(goal, .dropped)
              onClose()
            }
          } else {
            Button("Make active again") {
              model.setGoalStatus(goal, .active)
              onClose()
            }
          }
        }
        Spacer()
        Button("Cancel", action: onClose).keyboardShortcut(.cancelAction)
        Button("Save") {
          goal.name = goal.name.trimmingCharacters(in: .whitespaces)
          model.saveGoal(goal, serving: serving)
          onClose()
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(goal.name.trimmingCharacters(in: .whitespaces).isEmpty)
      }
      .buttonBorderShape(.capsule)
      .controlSize(.small)
    }
  }

  /// A target year suggests a horizon; the owner can still pick another one after.
  func suggestHorizon() {
    if let year = goal.targetYear { goal.horizon = model.suggestedHorizon(targetYear: year) }
  }

  func binding(_ id: UUID) -> Binding<Bool> {
    Binding(
      get: { serving.contains(id) },
      set: { on in
        if on { serving.insert(id) } else { serving.remove(id) }
      })
  }
}

/// Which goal a project serves, as one picker: Settings, the Weekly Review and onboarding all
/// use it, so the options read the same everywhere.
struct GoalPicker: View {
  let model: AppModel
  @Binding var selection: UUID?

  var body: some View {
    Picker("Serves", selection: $selection) {
      Text("No goal").tag(UUID?.none)
      ForEach(model.goals.filter { $0.status == .active }, id: \.id) {
        Text($0.name).tag(UUID?.some($0.id))
      }
    }
    .labelsHidden()
    .fixedSize()
  }
}

extension GoalPicker {
  /// Saves the choice at once.
  init(model: AppModel, project: ProjectRecord) {
    self.init(
      model: model,
      selection: Binding(get: { project.goalId }, set: { model.setGoal($0, for: project) }))
  }
}
