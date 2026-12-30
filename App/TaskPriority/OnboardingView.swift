import SwiftUI
import TaskPriorityApple
import TaskPriorityCore
import TaskPriorityStore

/// Onboarding wizard, goals first (C27, C41): areas, optional goals, Reminders list roles,
/// optional project-goal links, calendar, then preview and apply. One thing per step. Reopened
/// after setup, it starts at an overview of what is saved, with a shortcut to each section.
struct OnboardingView: View {
  enum Step: Int, CaseIterable {
    case areas, goals, lists, links, calendar, apply
    var title: String {
      switch self {
      case .areas: "Areas"
      case .goals: "Goals"
      case .lists: "Reminders lists"
      case .links: "Projects and goals"
      case .calendar: "Calendar"
      case .apply: "Preview and apply"
      }
    }
  }

  @Bindable var model: AppModel
  /// The step to open at, skipping the overview, such as `TP_OPEN=onboarding:apply`
  /// (`LaunchOptions`) asks for; nil starts as usual.
  let start: Step?
  @State private var step: Step
  @State private var choices: [String: AppModel.ListChoice] = [:]
  @State private var asNext = true
  @State private var preview: [AppModel.ListPreview] = []
  @State private var result: String?
  @State private var applying = false
  @State private var series: [CalendarSeries] = []
  @State private var calendarTab: String?
  /// Links chosen in the linking step, saved only on Apply, after new projects exist.
  @State private var links: [AppModel.LinkKey: UUID?] = [:]
  @State private var editingGoal: Goal?
  /// Set when the wizard opens after setup was done once: show the section chooser.
  @State private var showsOverview = false

  init(model: AppModel, start: Step? = nil) {
    _model = Bindable(model)
    self.start = start
    _step = State(initialValue: start ?? .areas)
  }

  var activeGoals: [Goal] { model.goals.map(\.goal).filter { $0.status == .active } }

  /// The linking step shows only when there is something to link.
  var steps: [Step] {
    let linkable = !activeGoals.isEmpty && !model.linkCandidates(choices).isEmpty
    return Step.allCases.filter { $0 != .links || linkable }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if showsOverview {
        HStack(spacing: 14) {
          SymbolTile(systemName: "sparkles", color: .blue, size: 46)
          Text("Set up Tsunneko").font(.largeTitle.weight(.bold))
        }
      } else {
        StepHeader(
          title: "Set up Tsunneko", systemImage: "sparkles",
          step: steps.firstIndex(of: step) ?? 0, count: steps.count, stepTitle: step.title)
      }
      VStack(alignment: .leading, spacing: 12) {
        if showsOverview {
          overview
        } else {
          switch step {
          case .areas: areasStep
          case .goals: goalsStep
          case .lists: listsStep
          case .links: linksStep
          case .calendar: calendarStep
          case .apply:
            ScrollView {
              VStack(alignment: .leading, spacing: 12) { applyStep }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 12)
    // Back and Next sit on a glass bar, as in the Weekly and Annual Review.
    .safeAreaBar(edge: .bottom) {
      if !showsOverview && editingGoal == nil {
        HStack {
          if step != .areas && result == nil {
            Button("Back") { move(-1) }.buttonStyle(.glass)
          }
          Spacer()
          if step != .apply {
            Button(step == .goals ? "Continue to Reminders lists" : "Next") { move(1) }
              .buttonStyle(.glassProminent)
              .disabled(step == .areas && model.areas.isEmpty)
          }
        }
        .controlSize(.large)
        .padding(.horizontal, 24).padding(.vertical, 14)
      }
    }
    .onAppear {
      // Decided before the default areas are seeded: seeding is not finishing setup.
      showsOverview = !model.needsOnboarding && start == nil
      model.seedDefaultAreas()
      choices = model.savedListChoices
      if step == .apply { Task { preview = await model.preview(choices, asNext: asNext) } }
    }
    .frame(minWidth: 760, minHeight: 560, alignment: .topLeading)
    .windowPage()
  }

  func move(_ offset: Int) {
    let visible = steps
    guard let index = visible.firstIndex(of: step), visible.indices.contains(index + offset)
    else { return }
    step = visible[index + offset]
    if step == .apply { Task { preview = await model.preview(choices, asNext: asNext) } }
  }

  // MARK: Overview, when setup is reopened

  @ViewBuilder var overview: some View {
    Text("Setup is done. Open the section you want to change; everything else stays as it is.")
      .foregroundStyle(.secondary)
    let linked = model.projects.filter { $0.goalId != nil }.count
    let roles = model.savedListChoices.count
    let classified = model.classifications.count
    VStack(spacing: 0) {
      overviewRow(
        .areas, "square.grid.2x2", model.areas.map(\.name).joined(separator: ", "))
      Divider().padding(.leading, 44)
      overviewRow(
        .goals, "flag",
        "\(activeGoals.count) active \(activeGoals.count == 1 ? "goal" : "goals"), \(linked) linked \(linked == 1 ? "project" : "projects")"
      )
      Divider().padding(.leading, 44)
      overviewRow(
        .lists, "list.bullet", "\(roles) \(roles == 1 ? "list has" : "lists have") a role")
      Divider().padding(.leading, 44)
      overviewRow(
        .calendar, "calendar",
        "\(classified) \(classified == 1 ? "entry" : "entries") classified")
    }
    .group()
    HStack {
      Button("Walk through every step") {
        step = .areas
        showsOverview = false
      }
      Spacer()
      Button("Done") { NSApplication.shared.keyWindow?.close() }
        .buttonStyle(.borderedProminent)
    }
    .buttonBorderShape(.capsule)
  }

  func overviewRow(_ target: Step, _ symbol: String, _ summary: String) -> some View {
    HStack(spacing: 10) {
      SymbolTile(systemName: symbol, color: .blue, size: 24)
      VStack(alignment: .leading, spacing: 2) {
        Text(target == .goals ? "Goals and project links" : target.title)
        Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer()
      Button("Open") {
        step = target
        showsOverview = false
      }
      .buttonBorderShape(.capsule).controlSize(.small)
    }
    .padding(.vertical, 8).padding(.horizontal, 10)
  }

  // MARK: Areas

  @ViewBuilder var areasStep: some View {
    Text(
      "Areas are the parts of your life your time goes to. Click an area to change its name, kind or planned hours per week. Work hours rank work first; outside them, personal and free time come first."
    )
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)
    // The page shows through; macOS draws the form's groups slightly darker than the page.
    Form {
      // A first setup in the Mac App Store build can start from the personal build's data.
      #if APP_STORE
        if model.needsOnboarding {
          Section("Earlier version") { ImportEarlierVersion(model: model) }
        }
      #endif
      AreasEditor(model: model)
    }
    .formStyle(.grouped)
    .scrollContentBackground(.hidden)
  }

  // MARK: Goals (optional)

  @ViewBuilder var goalsStep: some View {
    if let goal = editingGoal {
      ScrollView {
        GoalEditor(model: model, goal: goal) { editingGoal = nil }.padding(.trailing, 8)
      }
    } else {
      Text(
        "Goals say what your projects are for: outcomes you have committed to, this year, in the next two years or in the long term. If you already have one in mind, add it now and your projects can serve it. If not, continue; you can add goals later in the Goals tab of the main window, opened from the window button at the bottom of the menu."
      )
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      if !activeGoals.isEmpty {
        VStack(spacing: 0) {
          ForEach(activeGoals) { goal in
            HStack {
              Text(goal.name)
              Text(goal.horizon.title).font(.caption).foregroundStyle(.secondary)
              Spacer()
              Button("Edit…") { editingGoal = goal }.controlSize(.small)
            }
            .padding(.vertical, 6).padding(.horizontal, 10)
          }
        }
        .group()
      }
      Button(activeGoals.isEmpty ? "Set a goal first…" : "Add another goal…") {
        let area = model.areas.first { $0.kind == .personal } ?? model.areas.first
        if let area { editingGoal = Goal(name: "", areaID: area.id, horizon: .thisYear) }
      }
      .buttonStyle(.bordered).buttonBorderShape(.capsule)
    }
  }

  // MARK: Project-goal links (optional)

  @ViewBuilder var linksStep: some View {
    Text(
      "Which goal does each project serve? Pick one, or leave No goal: upkeep does not need one. Links are saved when you apply, and they do not change what Now picks."
    )
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)
    ScrollView {
      VStack(spacing: 0) {
        ForEach(model.linkCandidates(choices)) { candidate in
          HStack {
            Text(candidate.name)
            Text(model.areas.first { $0.id == candidate.areaID }?.name ?? "")
              .font(.caption).foregroundStyle(.secondary)
            if candidate.isNew {
              Text("New").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            GoalPicker(
              model: model,
              selection: Binding(
                get: { links[candidate.key] ?? candidate.current },
                set: { value in links[candidate.key] = .some(value) }))
          }
          .padding(.vertical, 6).padding(.horizontal, 10)
        }
      }
      .group()
    }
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

  // MARK: Reminders list mapping

  var listsStep: some View {
    ListRolesEditor(model: model, choices: $choices, asNext: $asNext)
  }

  // MARK: Preview and apply

  @ViewBuilder var applyStep: some View {
    Text("A snapshot of every reminder is saved first, so this can be undone.")
      .foregroundStyle(.secondary)
    ForEach(preview) { item in
      HStack(alignment: .top) {
        Text(item.title).frame(width: 180, alignment: .leading)
        Text(item.outcome).foregroundStyle(.secondary)
      }
    }
    let pending = pendingLinks
    if !pending.isEmpty {
      Text("Projects and goals").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
      ForEach(pending, id: \.project) { line in
        HStack(alignment: .top) {
          Text(line.project).frame(width: 180, alignment: .leading)
          Text(line.goal).foregroundStyle(.secondary)
        }
      }
    }
    Text(
      "Areas, goals and calendar classifications are saved as you edit them; Apply saves the list roles and project links."
    )
    .font(.caption).foregroundStyle(.secondary)
    if let result {
      Label(result, systemImage: "checkmark.circle").foregroundStyle(.green)
      Button("Done") { NSApplication.shared.keyWindow?.close() }
        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
    } else {
      Button(applying ? "Applying…" : "Apply") {
        applying = true
        // Taken before Apply, while new projects are still drafts keyed by their list.
        let candidates = model.linkCandidates(choices)
        Task {
          result = await model.applyOnboarding(choices, asNext: asNext)
          model.applyGoalLinks(links, candidates: candidates)
          applying = false
        }
      }
      .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
      .disabled(applying)
    }
  }
}

extension OnboardingView {
  /// Link changes the owner made, for the preview.
  var pendingLinks: [(project: String, goal: String)] {
    model.linkCandidates(choices).compactMap { candidate in
      guard let choice = links[candidate.key], choice != candidate.current else { return nil }
      let name = choice.flatMap { id in activeGoals.first { $0.id == id }?.name }
      return (candidate.name, name.map { "Serves \($0)" } ?? "No goal")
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
