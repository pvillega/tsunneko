import SwiftUI
import TaskPriorityApple
import TaskPriorityCore
import TaskPriorityStore

/// Onboarding wizard: areas, calendar classification, Reminders list mapping, apply.
/// One thing per step; projects come from mapping lists in step 3.
struct OnboardingView: View {
  enum Step: Int, CaseIterable {
    case areas, calendar, lists, apply
    var title: String {
      switch self {
      case .areas: "Areas"
      case .calendar: "Calendar"
      case .lists: "Reminders lists"
      case .apply: "Preview and apply"
      }
    }
  }

  @Bindable var model: AppModel
  @State private var step = Step.areas
  @State private var choices: [String: AppModel.ListChoice] = [:]
  @State private var asNext = true
  @State private var preview: [AppModel.ListPreview] = []
  @State private var result: String?
  @State private var applying = false
  @State private var series: [CalendarSeries] = []
  @State private var calendarTab: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      StepHeader(
        title: "Set up task-priority", systemImage: "sparkles", step: step.rawValue,
        count: Step.allCases.count, stepTitle: step.title)
      VStack(alignment: .leading, spacing: 12) {
        switch step {
        case .areas: areasStep
        case .calendar: calendarStep
        case .lists: listsStep
        case .apply:
          ScrollView {
            VStack(alignment: .leading, spacing: 12) { applyStep }
              .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      HStack {
        if step != .areas && result == nil {
          Button("Back") { step = Step(rawValue: step.rawValue - 1)! }
        }
        Spacer()
        if step != .apply {
          Button("Next") {
            step = Step(rawValue: step.rawValue + 1)!
            if step == .apply { Task { preview = await model.preview(choices, asNext: asNext) } }
          }
          .buttonStyle(.borderedProminent)
          .disabled(step == .areas && model.areas.isEmpty)
        }
      }
      .buttonBorderShape(.capsule)
      .controlSize(.large)
    }
    .padding(20)
    .onAppear {
      model.seedDefaultAreas()
      choices = model.savedListChoices
    }
    .frame(minWidth: 760, minHeight: 560, alignment: .topLeading)
  }

  // MARK: Step 1, areas

  @ViewBuilder var areasStep: some View {
    Text(
      "Areas are the parts of your life your time goes to. Click an area to change its name, kind or planned hours per week. Work hours rank work first; outside them, personal and free time come first."
    )
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)
    Form { AreasEditor(model: model) }
      .formStyle(.grouped)
  }

  // MARK: Step 2, calendar classification (SQLite only)

  var calendarNames: [String: String] { model.bridge.calendars().displayNames }

  /// Calendars with something to classify, by name.
  var calendarTabs: [(id: String, name: String)] {
    let names = calendarNames
    return Set(series.map(\.calendarID)).map { (id: $0, name: names[$0] ?? "Calendar") }
      .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  @ViewBuilder var calendarStep: some View {
    Text(
      "Tell the app what your repeating and all-day events are. This is stored only in the app; your calendar is not changed. Entries filled in from their names are highlighted: check them."
    )
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)
    VStack(alignment: .leading, spacing: 8) {
      if series.isEmpty {
        Text("No repeating or all-day events found.").foregroundStyle(.secondary)
      } else {
        // A tab strip of our own: TabView puts its tabs in the window toolbar on macOS 27.
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 6) {
            ForEach(calendarTabs, id: \.id) { tab in
              let unset = series.filter {
                $0.calendarID == tab.id && model.classifications[$0.id] == nil
              }.count
              Button {
                calendarTab = tab.id
              } label: {
                HStack(spacing: 4) {
                  Text(tab.name)
                  if unset > 0 {
                    Text("\(unset)").font(.caption.monospacedDigit())
                      .padding(.horizontal, 5)
                      .background(.secondary.opacity(0.25), in: Capsule())
                  }
                }
              }
              .buttonStyle(.bordered).buttonBorderShape(.capsule)
              .tint(calendarTab == tab.id ? .accentColor : nil)
              .help(unset > 0 ? "\(unset) not set" : "All set")
            }
          }
        }
        if let calendarTab { calendarTabContent(calendarTab) }
      }
    }
    .frame(maxHeight: .infinity, alignment: .top)
    .onAppear {
      series = model.calendarSeries()
      model.prefillClassifications(series)
      if calendarTab == nil { calendarTab = calendarTabs.first?.id }
    }
  }

  /// Unknown entries first, then the ones filled in for review, then the ones already decided.
  func calendarTabContent(_ calendarID: String) -> some View {
    let classes = model.classifications
    let review = model.classificationsToReview
    let items = series.filter { $0.calendarID == calendarID }.sorted {
      func rank(_ s: CalendarSeries) -> Int {
        classes[s.id] == nil ? 0 : review.contains(s.id) ? 1 : 2
      }
      return (rank($0), $0.isAllDay ? 0 : 1, $0.title) < (rank($1), $1.isAllDay ? 0 : 1, $1.title)
    }
    return VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(
          "\(items.count) \(items.count == 1 ? "entry" : "entries"), \(items.filter { classes[$0.id] == nil }.count) not set"
        )
        .font(.caption).foregroundStyle(.secondary)
        Spacer()
        // Same options in the same order as each entry's picker.
        Menu("Mark all as…") {
          Button("Not set") { for item in items { model.classify(item, nil, among: series) } }
          Divider()
          ForEach(EventClassification.allCases, id: \.self) { value in
            Button(value.label) {
              for item in items { model.classify(item, value, among: series) }
            }
          }
        }
        .fixedSize()
      }
      // A calendar's name only prompts; setting its entries is the owner's decision.
      if let kind = EventClassification.suggested(
        name: model.bridge.calendars().first { $0.id == calendarID }?.title ?? "")
      {
        Label(
          "This calendar's name suggests \(kind.label.lowercased()) entries. Nothing is set for you: use Mark all as… to set them all, then change the ones that differ.",
          systemImage: "lightbulb"
        )
        .font(.caption).foregroundStyle(.secondary)
      }
      List(items) { item in
        seriesRow(item, value: classes[item.id], toReview: review.contains(item.id))
      }
      .listStyle(.bordered(alternatesRowBackgrounds: false))
    }
    .padding(8)
  }

  func seriesRow(_ item: CalendarSeries, value: EventClassification?, toReview: Bool) -> some View {
    HStack {
      VStack(alignment: .leading, spacing: 2) {
        Text(item.title)
        Text(
          "\(item.isAllDay ? "All day" : "Repeating") · next \(item.next.formatted(date: .abbreviated, time: item.isAllDay ? .omitted : .shortened))"
        )
        .font(.caption).foregroundStyle(.secondary)
        if toReview {
          Label("Suggested from the name. Check it.", systemImage: "wand.and.stars")
            .font(.caption).foregroundStyle(.orange)
        }
      }
      Spacer()
      if toReview {
        Button("Looks right") { model.confirmClassification(item) }.controlSize(.small)
      }
      Picker(
        "",
        selection: Binding(get: { value }, set: { model.classify(item, $0, among: series) })
      ) {
        Text("Not set").tag(EventClassification?.none)
        ForEach(EventClassification.allCases, id: \.self) {
          Text($0.label).tag(Optional($0))
        }
      }
      .labelsHidden()
      .frame(width: 170)
    }
    .padding(.vertical, 3)
    .padding(.horizontal, 6)
    .background(
      toReview ? Color.orange.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
  }

  // MARK: Step 3, Reminders list mapping

  var listsStep: some View {
    ListRolesEditor(model: model, choices: $choices, asNext: $asNext)
  }

  // MARK: Step 4, preview and apply

  @ViewBuilder var applyStep: some View {
    Text("A snapshot of every reminder is saved first, so this can be undone.")
      .foregroundStyle(.secondary)
    ForEach(preview) { item in
      HStack(alignment: .top) {
        Text(item.title).frame(width: 180, alignment: .leading)
        Text(item.outcome).foregroundStyle(.secondary)
      }
    }
    if let result {
      Label(result, systemImage: "checkmark.circle").foregroundStyle(.green)
      Button("Done") { NSApplication.shared.keyWindow?.close() }
        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
    } else {
      Button(applying ? "Applying…" : "Apply") {
        applying = true
        Task {
          result = await model.applyOnboarding(choices, asNext: asNext)
          applying = false
        }
      }
      .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
      .disabled(applying)
    }
  }
}

extension EventClassification {
  var label: String {
    switch self {
    case .timeOff: "Time off / holiday"
    case .birthday: "Birthday"
    case .anniversary: "Anniversary"
    case .busy: "Busy"
    case .info: "Info only"
    case .ignore: "Ignore"
    }
  }
}
