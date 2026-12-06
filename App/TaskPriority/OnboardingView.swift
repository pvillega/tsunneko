import SwiftUI
import TaskPriorityApple
import TaskPriorityCore
import TaskPriorityStore

/// Onboarding wizard (C27): areas, calendar classification, Reminders list mapping, apply.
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
  @State private var projectAreas: [String: UUID] = [:]
  @State private var asNext = true
  @State private var preview: [AppModel.ListPreview] = []
  @State private var result: String?
  @State private var applying = false

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Set up task-priority").font(.title2.weight(.semibold))
        Spacer()
        Text("\(step.rawValue + 1) of \(Step.allCases.count): \(step.title)").foregroundStyle(
          .secondary)
      }
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          switch step {
          case .areas: AreasSettings(model: model).frame(height: 360)
          case .calendar: calendar
          case .lists: lists
          case .apply: apply
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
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
    .onAppear { choices = model.savedListChoices }
    .frame(minWidth: 680, minHeight: 560, alignment: .topLeading)
  }

  // MARK: Calendar classification (SQLite only)

  @ViewBuilder var calendar: some View {
    Text(
      "Tell the app what your repeating and all-day events are. This is stored only in the app; your calendar is not changed."
    )
    .foregroundStyle(.secondary)
    let series = model.calendarSeries()
    if series.isEmpty { Text("No repeating or all-day events found.").foregroundStyle(.secondary) }
    ForEach(series) { item in
      HStack {
        VStack(alignment: .leading) {
          Text(item.title)
          Text(
            "\(item.calendar) · \(item.isAllDay ? "all day" : "repeating") · next \(item.next.formatted(date: .abbreviated, time: item.isAllDay ? .omitted : .shortened))"
          )
          .font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        Picker(
          "",
          selection: Binding(
            get: { model.classifications[item.id] }, set: { model.classify(item, $0) })
        ) {
          Text("Not set").tag(EventClassification?.none)
          Text("Time off / holiday").tag(Optional(EventClassification.timeOff))
          Text("Birthday").tag(Optional(EventClassification.birthday))
          Text("Busy").tag(Optional(EventClassification.busy))
          Text("Info only").tag(Optional(EventClassification.info))
          Text("Ignore").tag(Optional(EventClassification.ignore))
        }
        .labelsHidden()
        .frame(width: 180)
      }
    }
  }

  // MARK: Reminders list mapping

  @ViewBuilder var lists: some View {
    Text(
      "Give each existing list a role. Nothing moves: lists keep their reminders. \"Split later\" leaves a list alone until you sort it out."
    )
    .foregroundStyle(.secondary)
    Toggle(
      "Treat reminders in area and project lists as next actions (otherwise they go to the inbox)",
      isOn: $asNext)
    ForEach(model.bridge.reminderLists(), id: \.id) { list in
      HStack {
        Text(list.title).frame(width: 180, alignment: .leading)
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
        .frame(width: 200)
        if case .newProject(_, let areaID) = choices[list.id] {
          Picker(
            "in",
            selection: Binding(
              get: { areaID },
              set: { choices[list.id] = .newProject(name: list.title, areaID: $0) })
          ) {
            ForEach(model.areas, id: \.id) { Text($0.name).tag($0.id) }
          }
          .frame(width: 160)
        }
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

  // MARK: Preview and apply

  @ViewBuilder var apply: some View {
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
