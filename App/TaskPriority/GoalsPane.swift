import SwiftUI
import TaskPriorityCore
import TaskPriorityStore

/// The Goals tab of the main window (C41): active goals by horizon, each with why it matters, its latest check-in
/// and the projects that serve it. Achieved and dropped goals fold away at the bottom.
struct GoalsPane: View {
  let model: AppModel
  @State private var editing: Goal?
  @State private var showsClosed = false
  /// The goal whose card or row has keyboard focus. After the editor closes, focus returns to
  /// the goal it edited, not to the window's first control.
  @FocusState private var focused: UUID?

  var body: some View {
    Group {
      if let goal = editing {
        GoalEditor(model: model, goal: goal) {
          editing = nil
          // The card exists only once the list is back on screen.
          DispatchQueue.main.async { focused = goal.id }
        }
      } else {
        list
      }
    }
    .toolbar {
      if editing == nil {
        ToolbarItem(placement: .primaryAction) {
          Button("Add goal…", systemImage: "plus") { editing = newGoal() }
            .labelStyle(.titleAndIcon)
            .buttonStyle(.glassProminent)
            .disabled(model.areas.isEmpty)
        }
      }
    }
  }

  var list: some View {
    let goals = model.goals.map(\.goal)
    let active = goals.filter { $0.status == .active }
    let closed = goals.filter { $0.status != .active }
    return VStack(alignment: .leading, spacing: 10) {
      Text("What your projects are for").helperText()
      if active.isEmpty {
        Group {
          if closed.isEmpty {
            Text(
              "No goals yet. A goal is an outcome you have committed to, with a horizon. Ideas you are not committed to belong in Someday."
            )
          } else {
            Text(
              "No active goals. Add one, or open an achieved or dropped goal below and make it active again."
            )
          }
        }
        .font(.callout).foregroundStyle(.secondary)
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).group()
      }
      ForEach(Goal.Horizon.allCases, id: \.self) { horizon in
        let inHorizon = active.filter { $0.horizon == horizon }
        if !inHorizon.isEmpty {
          GroupHeader(title: horizon.title, systemImage: horizon.symbol, tint: .accentColor)
            .padding(.top, 14)
          ForEach(inHorizon) { goal in
            Button {
              editing = goal
            } label: {
              GoalCard(model: model, goal: goal)
            }
            .buttonStyle(.plain)
            .focused($focused, equals: goal.id)
          }
        }
      }
      if !closed.isEmpty {
        DisclosureGroup("Achieved and dropped (\(closed.count))", isExpanded: $showsClosed) {
          VStack(spacing: 0) {
            ForEach(closed) { goal in
              Button {
                editing = goal
              } label: {
                closedRow(goal)
              }
              .buttonStyle(.plain)
              .focused($focused, equals: goal.id)
            }
          }
          .group()
        }
        .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
        .padding(.top, 14)
      }
    }
  }

  /// An achieved or dropped goal: its mark, name and the day it closed.
  func closedRow(_ goal: Goal) -> some View {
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
  @FocusState private var focus: Field?
  private let isNew: Bool

  enum Field { case name, actions }

  init(model: AppModel, goal: Goal, onClose: @escaping () -> Void) {
    self.model = model
    self.onClose = onClose
    _goal = State(initialValue: goal)
    _serving = State(initialValue: Set(model.projects(serving: goal.id).map(\.id)))
    _hasTarget = State(initialValue: goal.targetYear != nil)
    isNew = !model.goals.contains { $0.id == goal.id }
  }

  var body: some View {
    let year = Calendar.current.component(.year, from: AppClock.now)
    // The page scrolls, but macOS doesn't scroll a focused button into view: at the window's
    // smallest height the action row starts below the edge, so Tab brings it up here.
    ScrollViewReader { proxy in
      form(year: year)
        .onChange(of: focus) { _, field in
          if field == .actions { withAnimation { proxy.scrollTo(Field.actions, anchor: .bottom) } }
        }
    }
    // The form takes focus for its first control after onAppear, so the Goal field asks a turn later.
    .onAppear { DispatchQueue.main.async { focus = .name } }
  }

  func form(year: Int) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(isNew ? "New goal" : "Edit goal").font(.headline)
      Form {
        TextField("Goal", text: $goal.name, prompt: Text("Run a half marathon"))
          .focused($focus, equals: .name)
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
            .focused($focus, equals: .actions)
            Button("Drop") {
              model.setGoalStatus(goal, .dropped)
              onClose()
            }
            .focused($focus, equals: .actions)
          } else {
            Button("Make active again") {
              model.setGoalStatus(goal, .active)
              onClose()
            }
            .focused($focus, equals: .actions)
          }
        }
        Spacer()
        Button("Cancel", action: onClose).keyboardShortcut(.cancelAction)
          .focused($focus, equals: .actions)
        Button("Save") {
          goal.name = goal.name.trimmingCharacters(in: .whitespaces)
          model.saveGoal(goal, serving: serving)
          onClose()
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.return, modifiers: .command)
        .focused($focus, equals: .actions)
        .disabled(goal.name.trimmingCharacters(in: .whitespaces).isEmpty)
      }
      .buttonBorderShape(.capsule)
      .controlSize(.small)
      // Room under the capsules, so scrolling to the row clears the window's rounded corner.
      .padding(.bottom, 12)
      .id(Field.actions)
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
    .accessibilityIdentifier("goalPicker")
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
