import SwiftUI
import TaskPriorityCore
import TaskPriorityStore

/// The Weekly Review wizard (C11, flow 5): get clear, get current, plan the week, get creative.
struct WeeklyReviewView: View {
  enum Step: Int, CaseIterable {
    case clear, calendar, current, plan, creative
    var title: String {
      switch self {
      case .clear: "Get clear"
      case .calendar: "Calendar and holidays"
      case .current: "Get current"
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
      HStack {
        Text("Weekly Review").font(.title2.weight(.semibold))
        Spacer()
        Text("\(step.rawValue + 1) of \(Step.allCases.count): \(step.title)")
          .foregroundStyle(.secondary)
      }
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          switch step {
          case .clear: clear
          case .calendar: calendar
          case .current: current
          case .plan: plan
          case .creative: creative
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      Divider()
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
      Button("Find duplicates with Codex") { model.findDuplicates() }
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
          Button("Drop") { model.setStatus(item.id, .dropped) }
        }
      }
    }
  }

  @ViewBuilder var calendar: some View {
    let days = (0..<14).map {
      Calendar.current.date(
        byAdding: .day, value: $0, to: Calendar.current.startOfDay(for: Date()))!
    }
    let events = (try? model.engineContext().events) ?? []
    RitualSection("Next two weeks: mark days off (C28)") {
      ForEach(days, id: \.self) { day in
        let allDay = events.filter {
          $0.isAllDay && $0.start <= day && $0.end > day
        }
        HStack {
          Text(day.formatted(.dateTime.weekday(.abbreviated).day().month()))
            .frame(width: 110, alignment: .leading)
          Text(allDay.map(\.title).joined(separator: ", ")).font(.caption)
            .foregroundStyle(.secondary).lineLimit(1)
          Spacer()
          Picker(
            "",
            selection: Binding(
              get: { model.holidayChoice(day) }, set: { model.setHoliday(day, $0) })
          ) {
            ForEach(HolidayChoice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }
          .labelsHidden()
          .fixedSize()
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
      RitualSection("Capacity this week (Q14)") {
        ProgressView(value: min(capacity.load, 1.2), total: 1.2)
          .tint(capacity.level == .red ? .red : capacity.level == .amber ? .orange : .green)
        Text(
          "\(capacity.plannedMinutes / 60) h planned of \(capacity.availableMinutes / 60) h available (\(Int(capacity.load * 100))%)."
        )
        .font(.caption)
      }
    }
    RitualSection("Order the week with FVP (Q12)") {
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
