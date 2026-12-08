import SwiftUI
import TaskPriorityApple
import TaskPriorityStore

/// Gives each Reminders list a role, the same in onboarding and in Settings › Lists. Onboarding
/// applies the roles at its last step; Settings passes `create`, and applies each change itself.
struct ListRolesEditor: View {
  let model: AppModel
  @Binding var choices: [String: AppModel.ListChoice]
  @Binding var asNext: Bool
  /// Settings only: creates the new project chosen for a list, once its area is picked.
  var create: ((String) -> Void)?
  @State private var selectedList: String?
  @State private var entries: [ReminderEntry] = []

  var body: some View {
    VStack(alignment: .leading, spacing: 12) { content }
  }

  @ViewBuilder var content: some View {
    Text(
      "Give each existing list a role. Your lists stay yours: task-priority reads them but moves nothing out and adds no new tasks; new tasks go into its own lists. \"Split later\" leaves a list alone until you sort it out. Select a list to see what is in it."
    )
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)
    Toggle(
      "Treat reminders in area and project lists as next actions (otherwise they go to the inbox)",
      isOn: $asNext)
    // Only the owner's lists get a role; task-priority's own lists are where new tasks go.
    let appLists = model.appListIDs
    let lists = model.bridge.reminderLists().filter { !appLists.contains($0.id) }
    let names = lists.displayNames
    HStack(alignment: .top, spacing: 12) {
      List(lists, id: \.id, selection: $selectedList) { list in
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text(names[list.id] ?? list.title)
            Text("\(openCount(list.id)) open").font(.caption).foregroundStyle(.secondary)
          }
          Spacer()
          rolePicker(for: list)
        }
        .padding(.vertical, 2)
        .tag(list.id)
      }
      .listStyle(.bordered(alternatesRowBackgrounds: false))
      .frame(minWidth: 430)
      listPreview(lists.first { $0.id == selectedList }, names: names)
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

  @ViewBuilder func listPreview(_ list: EventKitBridge.ListInfo?, names: [String: String])
    -> some View
  {
    VStack(alignment: .leading, spacing: 6) {
      if let list {
        Text(names[list.id] ?? list.title).font(.headline)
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
        ForEach(SpecialLists.keys, id: \.key) { Text($0.title).tag($0.key) }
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
        if let create { Button("Create project") { create(list.id) }.controlSize(.small) }
      }
    }
  }

  func kind(of choice: AppModel.ListChoice?) -> String {
    switch choice ?? .splitLater {
    case .splitLater: "split"
    case .area(let id): "area:\(id)"
    case .project(let id): "proj:\(id)"
    case .newProject: "project"
    case let special: AppModel.listKeys[special]!
    }
  }

  func setKind(_ kind: String, for list: EventKitBridge.ListInfo) {
    switch kind {
    case "split": choices[list.id] = .splitLater
    case "project":
      if let area = model.areas.first?.id {
        choices[list.id] = .newProject(name: list.title, areaID: area)
      }
    case _ where kind.hasPrefix("list."):
      choices[list.id] = AppModel.listKeys.first { $0.value == kind }?.key
    default:
      guard let id = UUID(uuidString: String(kind.dropFirst(5))) else { return }
      choices[list.id] = kind.hasPrefix("proj:") ? .project(id) : .area(id)
    }
  }
}
