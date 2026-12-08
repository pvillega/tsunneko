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
      ReviewStepButtons(step: $step) { model.finishRitual(.weeklyReview, outcome: .done) }
    }
    // The duplicate check runs by itself each time the review opens (7b); merges still need a click.
    .onAppear {
      if model.duplicateSearch != .running && model.codex != nil { model.findDuplicates() }
    }
  }

  // MARK: Steps

  @ViewBuilder var clear: some View {
    RitualSection("Inbox", systemImage: "tray.fill", tint: .blue) {
      let count = model.inbox.count
      RitualRow(
        title: Text(
          count == 0
            ? "Inbox zero."
            : "\(count) \(count == 1 ? "item" : "items") to clarify. Process them from the menu's Inbox pane."
        ),
        detail: model.duplicateSearch != .running && model.codex == nil
          ? Text(model.codexStatus) : nil
      ) {
        SymbolTile(systemName: "tray.and.arrow.down.fill", color: .blue, size: 24)
      }
      if model.duplicateSearch == .running {
        HStack(spacing: 6) {
          ProgressView().controlSize(.small)
          Text("Checking the inbox and next actions for duplicates with Codex…")
            .foregroundStyle(.secondary)
        }
      }
    }
    DuplicateGroups(model: model)
    RitualSection("Changed in Reminders", systemImage: "arrow.triangle.2.circlepath") {
      let orphans = model.orphans
      if orphans.isEmpty { Text("Nothing went missing.").foregroundStyle(.secondary) }
      ForEach(orphans, id: \.id) { item in
        RitualRow(title: Text(item.title), detail: Text("deleted or moved away in Reminders")) {
          TaskIcon(systemName: "questionmark.circle", color: .orange)
        } trailing: {
          Button("Drop") { model.drop(item.id) }
        }
      }
    }
  }

  @ViewBuilder var current: some View {
    RitualSection("Waiting for", systemImage: "hourglass") {
      if model.waitingFor.isEmpty { Text("Nothing.").foregroundStyle(.secondary) }
      ForEach(model.waitingFor, id: \.id) { item in
        RitualRow(title: Text(item.title), detail: item.waitingFor.map { Text($0) }) {
          TaskIcon(systemName: "hourglass", color: .green)
        } trailing: {
          Button("Got it") { model.setStatus(item.id, .next) }
          Button("Done") { model.complete(item.id) }
        }
      }
    }
    RitualSection("Projects without a next action", systemImage: "folder") {
      let missing = model.projectsWithoutNextAction
      if missing.isEmpty { Text("Every active project has one.").foregroundStyle(.secondary) }
      ForEach(missing, id: \.id) { project in
        RitualRow(
          title: Text(project.name),
          detail: Text("Capture its next action, or mark it someday or done in Settings.")
        ) {
          AreaTile(model: model, areaID: project.areaId)
        }
      }
    }
    RitualSection("Projects with availability windows", systemImage: "calendar.badge.clock") {
      let windowed = model.projects.filter { !$0.windows.isEmpty && $0.status == .active }
      if windowed.isEmpty { Text("None.").foregroundStyle(.secondary) }
      ForEach(windowed, id: \.id) { project in
        RitualRow(
          title: Text(project.name),
          detail: Text("\(project.windows.count) window(s). Still right?")
        ) {
          AreaTile(model: model, areaID: project.areaId)
        }
      }
    }
    RitualSection("Limits", systemImage: "gauge.with.dots.needle.67percent") {
      let warnings = model.warnings(at: Date())
      if warnings.isEmpty { Text("Within your limits.").foregroundStyle(.secondary) }
      ForEach(warnings, id: \.self) {
        Label(model.describe($0), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
      }
    }
  }

  @ViewBuilder var plan: some View {
    if let capacity = model.capacityThisWeek(at: Date()) {
      let color: Color =
        capacity.level == .red ? .red : capacity.level == .amber ? .orange : .green
      RitualSection("Capacity this week", systemImage: "chart.bar.fill") {
        VStack(alignment: .leading, spacing: 8) {
          HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(capacity.plannedMinutes / 60)").font(.number(26))
            Text("h planned of \(capacity.availableMinutes / 60) h available")
              .font(.number(12, weight: .semibold)).foregroundStyle(.secondary)
            Spacer()
            Text("\(Int(capacity.load * 100))%").font(.number(18)).foregroundStyle(color)
          }
          GeometryReader { geo in
            ZStack(alignment: .leading) {
              Capsule().fill(.primary.opacity(0.07))
              Capsule().fill(color.gradient)
                .frame(width: geo.size.width * min(capacity.load, 1))
            }
          }
          .frame(height: 8)
        }
      }
    }
    if ordering {
      FVPChooser(model: model, items: model.nextActions) { order in
        model.applyPlan(order)
        ordering = false
      }
    } else {
      let next = model.nextActions.sorted { ($0.planRank ?? .max) < ($1.planRank ?? .max) }
      RitualSection("Order the week with FVP", systemImage: "list.number") {
        ForEach(Array(next.prefix(12).enumerated()), id: \.offset) { index, item in
          PlanRow(number: index + 1, title: item.title, minutes: item.estimateLikely)
        }
        Button("Start FVP") { ordering = true }.disabled(next.count < 2)
      }
    }
  }

  @ViewBuilder var creative: some View {
    RitualSection("Someday projects", systemImage: "folder") {
      let projects = model.projects.filter { $0.status == .someday }
      if projects.isEmpty { Text("None.").foregroundStyle(.secondary) }
      ForEach(projects, id: \.id) { project in
        RitualRow(title: Text(project.name)) {
          AreaTile(model: model, areaID: project.areaId)
        } trailing: {
          Button("Activate") {
            var copy = project
            copy.status = .active
            model.saveProject(copy)
          }
        }
      }
    }
    RitualSection("Someday / Maybe", systemImage: "sparkle") {
      if model.someday.isEmpty { Text("Nothing.").foregroundStyle(.secondary) }
      ForEach(model.someday, id: \.id) { item in
        RitualRow(title: Text(item.title)) {
          TaskIcon(systemName: "lightbulb", color: .yellow)
        } trailing: {
          Button("Make it a next action") { model.setStatus(item.id, .next) }
            .disabled(item.areaId == nil)
        }
      }
    }
    Label(
      "Anything new? Capture it from the menu; it lands in the inbox.", systemImage: "plus.circle"
    )
    .foregroundStyle(.secondary).padding(.horizontal, 10)
  }
}
