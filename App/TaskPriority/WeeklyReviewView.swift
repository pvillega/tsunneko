import SwiftUI
import TaskPriorityCore
import TaskPriorityStore

/// The Weekly Review wizard (C11, flow 5): get clear, get current, plan the week, get creative.
struct WeeklyReviewView: View {
  enum Step: Int, CaseIterable {
    case clear, current, goals, plan, creative
    var title: String {
      switch self {
      case .clear: "Get clear"
      case .current: "Get current"
      case .goals: "Goals"
      case .plan: "Plan the week"
      case .creative: "Get creative"
      }
    }
  }

  let model: AppModel
  @State private var step = Step.clear
  @State private var ordering = false

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      StepHeader(
        title: "Weekly Review", systemImage: "calendar.badge.checkmark", step: step.rawValue,
        count: Step.allCases.count, stepTitle: step.title)
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          switch step {
          case .clear: clear
          case .current: current
          case .goals: WeeklyGoalsStep(model: model)
          case .plan: plan
          case .creative: creative
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      HStack {
        if step != .clear {
          Button("Back") { step = Step(rawValue: step.rawValue - 1)! }
        }
        Spacer()
        if step == .creative {
          Button("Finish review") { model.finishRitual(.weeklyReview, outcome: .done) }
            .buttonStyle(.borderedProminent)
        } else {
          Button("Next") { step = Step(rawValue: step.rawValue + 1)! }
            .buttonStyle(.borderedProminent)
        }
      }
      .buttonBorderShape(.capsule)
      .controlSize(.large)
    }
    // The duplicate check runs by itself each time the review opens (7b); merges still need a click.
    .onAppear {
      if model.duplicateSearch != .running && model.codex != nil { model.findDuplicates() }
    }
  }

  // MARK: Steps

  @ViewBuilder var clear: some View {
    RitualSection("Inbox") {
      let count = model.inbox.count
      Text(
        count == 0
          ? "Inbox zero."
          : "\(count) \(count == 1 ? "item" : "items") to clarify. Process them from the menu's Inbox pane."
      )
      if model.duplicateSearch == .running {
        HStack(spacing: 6) {
          ProgressView().controlSize(.small)
          Text("Checking the inbox and next actions for duplicates with Codex…")
            .foregroundStyle(.secondary)
        }
      } else if model.codex == nil {
        Text(model.codexStatus).font(.caption).foregroundStyle(.secondary)
      }
      DuplicateGroups(model: model)
    }
    RitualSection("Changed in Reminders") {
      let orphans = model.orphans
      if orphans.isEmpty { Text("Nothing went missing.").foregroundStyle(.secondary) }
      ForEach(orphans, id: \.id) { item in
        HStack {
          Text(item.title)
          Text("deleted or moved away in Reminders").font(.caption).foregroundStyle(.secondary)
          Spacer()
          Button("Drop") { model.drop(item.id) }
        }
      }
    }
  }

  @ViewBuilder var current: some View {
    RitualSection("Waiting for") {
      if model.waitingFor.isEmpty { Text("Nothing.").foregroundStyle(.secondary) }
      ForEach(model.waitingFor, id: \.id) { item in
        HStack {
          Text(item.title)
          if let who = item.waitingFor { Text("— \(who)").foregroundStyle(.secondary) }
          Spacer()
          Button("Got it") { model.setStatus(item.id, .next) }
          Button("Done") { model.complete(item.id) }
        }
      }
    }
    RitualSection("Projects without a next action") {
      let missing = model.projectsWithoutNextAction
      if missing.isEmpty { Text("Every active project has one.").foregroundStyle(.secondary) }
      ForEach(missing, id: \.id) { project in
        Text("• \(project.name): capture its next action, or mark it someday or done in Settings.")
      }
    }
    RitualSection("Projects with availability windows") {
      let windowed = model.projects.filter { !$0.windows.isEmpty && $0.status == .active }
      if windowed.isEmpty { Text("None.").foregroundStyle(.secondary) }
      ForEach(windowed, id: \.id) {
        Text("• \($0.name): \($0.windows.count) window(s). Still right?")
      }
    }
    RitualSection("Limits") {
      let warnings = model.warnings(at: Date())
      if warnings.isEmpty { Text("Within your limits.").foregroundStyle(.secondary) }
      ForEach(warnings, id: \.self) {
        Label(model.describe($0), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
      }
    }
  }

  @ViewBuilder var plan: some View {
    if let capacity = model.capacityThisWeek(at: Date()) {
      RitualSection("Capacity this week") {
        ProgressView(value: min(capacity.load, 1.2), total: 1.2)
          .tint(capacity.level == .red ? .red : capacity.level == .amber ? .orange : .green)
        Text(
          "\(capacity.plannedMinutes / 60) h planned of \(capacity.availableMinutes / 60) h available (\(Int(capacity.load * 100))%)."
        )
        .font(.caption)
      }
    }
    RitualSection("Order the week with FVP") {
      if ordering {
        FVPChooser(model: model, items: model.nextActions) { order in
          model.applyPlan(order)
          ordering = false
        }
      } else {
        let next = model.nextActions.sorted { ($0.planRank ?? .max) < ($1.planRank ?? .max) }
        ForEach(Array(next.prefix(12).enumerated()), id: \.offset) { index, item in
          Text("\(index + 1). \(item.title)")
        }
        Button("Start FVP") { ordering = true }.disabled(next.count < 2)
      }
    }
  }

  @ViewBuilder var creative: some View {
    RitualSection("Someday projects") {
      let projects = model.projects.filter { $0.status == .someday }
      if projects.isEmpty { Text("None.").foregroundStyle(.secondary) }
      ForEach(projects, id: \.id) { project in
        HStack {
          Text(project.name)
          Spacer()
          Button("Activate") {
            var copy = project
            copy.status = .active
            model.saveProject(copy)
          }
        }
      }
    }
    RitualSection("Someday / Maybe") {
      if model.someday.isEmpty { Text("Nothing.").foregroundStyle(.secondary) }
      ForEach(model.someday, id: \.id) { item in
        HStack {
          Text(item.title)
          Spacer()
          Button("Make it a next action") { model.setStatus(item.id, .next) }
            .disabled(item.areaId == nil)
        }
      }
    }
    Text("Anything new? Capture it from the menu; it lands in the inbox.").foregroundStyle(
      .secondary)
  }
}
