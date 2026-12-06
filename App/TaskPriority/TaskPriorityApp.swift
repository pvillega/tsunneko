import SwiftUI
import TaskPriorityCore

/// The menu-bar app. Calendar access is read-only by design; the app never writes events.
@main
struct TaskPriorityApp: App {
  @State private var model = AppModel()

  var body: some Scene {
    MenuBarExtra("task-priority", systemImage: "checklist") {
      MenuContent(model: model)
    }
    .menuBarExtraStyle(.window)
  }
}

struct MenuContent: View {
  let model: AppModel

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if !model.hasAccess {
        Text("task-priority needs Reminders and Calendar access.")
        Button("Grant access") { Task { await model.start() } }
      }
      Divider()
      HStack {
        Text(model.lastSyncSummary).font(.caption).foregroundStyle(.secondary)
        Spacer()
        Button("Sync now") { model.syncNow() }
      }
      if let error = model.lastError {
        Text(error).font(.caption).foregroundStyle(.red)
      }
      Button("Quit") { NSApplication.shared.terminate(nil) }
    }
    .padding(12)
    .frame(width: 360)
  }
}
