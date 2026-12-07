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
  @State private var editingArea: UUID?
  @State private var series: [CalendarSeries] = []
  @State private var calendarTab: String?
  @State private var selectedList: String?
  @State private var entries: [ReminderEntry] = []

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Set up task-priority").font(.title2.weight(.semibold))
        Spacer()
        Text("\(step.rawValue + 1) of \(Step.allCases.count): \(step.title)").foregroundStyle(
          .secondary)
      }
      Divider()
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
      Divider()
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
    }
    .padding(20)
    .onAppear {
      model.seedDefaultAreas()
      choices = model.savedListChoices
    }
    .frame(minWidth: 760, minHeight: 560, alignment: .topLeading)
  }

  // MARK: Step 1, areas

  /// In the order they were created, so a row doesn't jump while its name is edited.
  var orderedAreas: [AreaRecord] { model.areas.sorted { $0.createdAt < $1.createdAt } }

  @ViewBuilder var areasStep: some View {
    Text(
      "Areas are the parts of your life your time goes to. Click an area to change its name, kind or planned hours per week. Work hours rank work first; outside them, personal and free time come first."
    )
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)
    List {
      ForEach(orderedAreas, id: \.id) { area in
        if editingArea == area.id {
          AreaEditor(model: model, area: area) { editingArea = nil }
        } else {
          HStack {
            VStack(alignment: .leading, spacing: 2) {
              Text(area.name.isEmpty ? "Untitled area" : area.name)
              Text("\(area.kind.label) · \(area.weeklyHours.formatted()) h per week")
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Edit") { editingArea = area.id }.buttonStyle(.borderless)
            if model.canRemove(area) {
              Button(role: .destructive) {
                model.removeArea(area)
              } label: {
                Image(systemName: "minus.circle")
              }
              .buttonStyle(.borderless)
              .help("Remove this area")
            }
          }
          .padding(.vertical, 4)
          .contentShape(Rectangle())
          .onTapGesture { editingArea = area.id }
        }
      }
    }
    .listStyle(.bordered(alternatesRowBackgrounds: false))
    Button {
      let area = AreaRecord(
        Area(name: "New area", kind: .personal, weeklyHours: 5), at: Date())
      model.saveArea(area)
      editingArea = area.id
    } label: {
      Label("Add area", systemImage: "plus")
    }
  }

  // MARK: Step 2, calendar classification (SQLite only)

  var calendarNames: [String: String] {
    Dictionary(model.bridge.calendars().map { ($0.id, $0.title) }) { first, _ in first }
  }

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
              .buttonStyle(.bordered)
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
      model.prefillClassifications(series, calendarNames: calendarNames)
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
        Menu("Mark all as…") {
          ForEach(EventClassification.allCases, id: \.self) { value in
            Button(value.label) {
              for item in items { model.classify(item, value, among: series) }
            }
          }
          Divider()
          Button("Not set") { for item in items { model.classify(item, nil, among: series) } }
        }
        .fixedSize()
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

  @ViewBuilder var listsStep: some View {
    Text(
      "Give each existing list a role. Nothing moves: lists keep their reminders. \"Split later\" leaves a list alone until you sort it out. Select a list to see what is in it."
    )
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)
    Toggle(
      "Treat reminders in area and project lists as next actions (otherwise they go to the inbox)",
      isOn: $asNext)
    let lists = model.bridge.reminderLists()
    // Lists with the same name in two accounts (iCloud and On My Mac) show their account.
    let shared = Dictionary(grouping: lists, by: \.title).filter { $0.value.count > 1 }.keys
    HStack(alignment: .top, spacing: 12) {
      List(lists, id: \.id, selection: $selectedList) { list in
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text(list.title)
            Text(
              shared.contains(list.title)
                ? "\(list.source) · \(openCount(list.id)) open" : "\(openCount(list.id)) open"
            )
            .font(.caption).foregroundStyle(.secondary)
          }
          Spacer()
          rolePicker(for: list)
        }
        .padding(.vertical, 2)
        .tag(list.id)
      }
      .listStyle(.bordered(alternatesRowBackgrounds: false))
      .frame(minWidth: 430)
      listPreview(lists.first { $0.id == selectedList })
        .frame(width: 250)
    }
    .frame(maxHeight: .infinity)
    .task {
      entries = await model.bridge.reminderEntries()
      if selectedList == nil { selectedList = lists.first?.id }
    }
  }

  func openCount(_ listID: String) -> Int {
    entries.filter { $0.listID == listID && !$0.isCompleted }.count
  }

  @ViewBuilder func listPreview(_ list: EventKitBridge.ListInfo?) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      if let list {
        Text(list.title).font(.headline)
        let open = entries.filter { $0.listID == list.id && !$0.isCompleted }
        if open.isEmpty {
          Text("No open reminders.").font(.callout).foregroundStyle(.secondary)
        } else {
          ScrollView {
            VStack(alignment: .leading, spacing: 6) {
              ForEach(open.prefix(30), id: \.id) { entry in
                Label(entry.title, systemImage: "circle").font(.callout).lineLimit(2)
              }
              if open.count > 30 {
                Text("and \(open.count - 30) more").font(.caption).foregroundStyle(.secondary)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
      } else {
        Text("Select a list to see its reminders.").foregroundStyle(.secondary)
      }
    }
    .padding(10)
    .frame(maxHeight: .infinity, alignment: .topLeading)
    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
  }

  @ViewBuilder func rolePicker(for list: EventKitBridge.ListInfo) -> some View {
    VStack(alignment: .trailing, spacing: 4) {
      Picker(
        "",
        selection: Binding(
          get: { kind(of: choices[list.id]) },
          set: { setKind($0, for: list) })
      ) {
        Text("Split later").tag("split")
        ForEach(model.areas, id: \.id) { Text("Area: \($0.name)").tag("area:\($0.id)") }
        ForEach(
          model.projects.filter { $0.reminderListID == list.id || $0.reminderListID == nil },
          id: \.id
        ) {
          Text("Project: \($0.name)").tag("proj:\($0.id)")
        }
        Text("New project…").tag("project")
        Text("Someday / Maybe").tag("someday")
        Text("Someday projects").tag("somedayProjects")
        Text("Waiting For").tag("waiting")
        Text("Rituals").tag("rituals")
      }
      .labelsHidden()
      .frame(width: 190)
      if case .newProject(_, let areaID) = choices[list.id] {
        Picker(
          "in",
          selection: Binding(
            get: { areaID },
            set: { choices[list.id] = .newProject(name: list.title, areaID: $0) })
        ) {
          ForEach(model.areas, id: \.id) { Text($0.name).tag($0.id) }
        }
        .frame(width: 190)
      }
    }
  }

  func kind(of choice: AppModel.ListChoice?) -> String {
    switch choice ?? .splitLater {
    case .splitLater: "split"
    case .area(let id): "area:\(id)"
    case .project(let id): "proj:\(id)"
    case .newProject: "project"
    case .someday: "someday"
    case .somedayProjects: "somedayProjects"
    case .waiting: "waiting"
    case .rituals: "rituals"
    }
  }

  func setKind(_ kind: String, for list: EventKitBridge.ListInfo) {
    switch kind {
    case "split": choices[list.id] = .splitLater
    case "project":
      if let area = model.areas.first?.id {
        choices[list.id] = .newProject(name: list.title, areaID: area)
      }
    case "someday": choices[list.id] = .someday
    case "somedayProjects": choices[list.id] = .somedayProjects
    case "waiting": choices[list.id] = .waiting
    case "rituals": choices[list.id] = .rituals
    default:
      guard let id = UUID(uuidString: String(kind.dropFirst(5))) else { return }
      choices[list.id] = kind.hasPrefix("proj:") ? .project(id) : .area(id)
    }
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
      Button("Done") { NSApplication.shared.keyWindow?.close() }.buttonStyle(.borderedProminent)
    } else {
      Button(applying ? "Applying…" : "Apply") {
        applying = true
        Task {
          result = await model.applyOnboarding(choices, asNext: asNext)
          applying = false
        }
      }
      .buttonStyle(.borderedProminent)
      .disabled(applying)
    }
  }
}

/// Inline editor for one area: name, kind and planned hours, saved as they change.
struct AreaEditor: View {
  let model: AppModel
  let area: AreaRecord
  let done: () -> Void

  func save(_ change: (inout AreaRecord) -> Void) {
    var copy = area
    change(&copy)
    model.saveArea(copy)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Name")
        TextField(
          "Name", text: Binding(get: { area.name }, set: { name in save { $0.name = name } })
        )
        .textFieldStyle(.roundedBorder)
        .labelsHidden()
      }
      HStack {
        Picker(
          "Kind", selection: Binding(get: { area.kind }, set: { kind in save { $0.kind = kind } })
        ) {
          ForEach([Area.Kind.work, .personal, .freeTime], id: \.self) { Text($0.label).tag($0) }
        }
        .fixedSize()
        // Work must keep at least one area.
        .disabled(model.isLastWorkArea(area))
        Spacer()
        Text("Hours per week")
        TextField(
          "Hours",
          value: Binding(get: { area.weeklyHours }, set: { h in save { $0.weeklyHours = h } }),
          format: .number
        )
        .textFieldStyle(.roundedBorder)
        .labelsHidden()
        .frame(width: 56)
        .multilineTextAlignment(.trailing)
        Stepper(
          "", value: Binding(get: { area.weeklyHours }, set: { h in save { $0.weeklyHours = h } }),
          in: 0...100
        )
        .labelsHidden()
      }
      HStack {
        Spacer()
        Button("Done", action: done).keyboardShortcut(.defaultAction)
      }
    }
    .padding(8)
    .background(.blue.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
  }
}

extension Area.Kind {
  var label: String {
    switch self {
    case .work: "Work"
    case .personal: "Personal"
    case .freeTime: "Free time"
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

/// Settings tab listing snapshots, with the restore drill (C25).
struct SnapshotSettings: View {
  let model: AppModel
  @State private var files: [URL] = []
  @State private var message: String?
  @State private var confirming: URL?

  var body: some View {
    Form {
      Section("Reminder snapshots (newest first, last 10 kept)") {
        ForEach(files, id: \.self) { file in
          HStack {
            Text(file.lastPathComponent).font(.callout.monospaced())
            Spacer()
            Button("Restore missing…") { confirming = file }
          }
        }
        if files.isEmpty { Text("No snapshots yet.").foregroundStyle(.secondary) }
        Text(
          "Restoring recreates reminders that were deleted since the snapshot. Existing reminders are not touched. Repeat rules cannot be restored."
        )
        .font(.caption).foregroundStyle(.secondary)
        if let message { Text(message).font(.caption) }
      }
    }
    .formStyle(.grouped)
    .onAppear { files = (try? model.sync.snapshots.files()) ?? [] }
    .confirmationDialog(
      "Recreate reminders missing since this snapshot?",
      isPresented: Binding(
        get: { confirming != nil }, set: { if !$0 { confirming = nil } })
    ) {
      Button("Restore") {
        if let file = confirming { message = model.restore(from: file) }
        confirming = nil
      }
    }
  }
}
