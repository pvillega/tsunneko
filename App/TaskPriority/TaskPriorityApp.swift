import EventKit
import SwiftUI
import TaskPriorityCore

/// M0 skeleton: a menu-bar app that asks for Reminders and Calendar access.
/// Calendar access is read-only by design; the app never writes events.
@main
struct TaskPriorityApp: App {
  @State private var access = AccessModel()

  var body: some Scene {
    MenuBarExtra("task-priority", systemImage: "checklist") {
      Text("Reminders: \(access.reminders)")
      Text("Calendar: \(access.calendar)")
      Divider()
      Button("Request access") { Task { await access.request() } }
      Button("Quit") { NSApplication.shared.terminate(nil) }
    }
  }
}

@MainActor @Observable
final class AccessModel {
  private let store = EKEventStore()
  var reminders = AccessModel.describe(.reminder)
  var calendar = AccessModel.describe(.event)

  func request() async {
    _ = try? await store.requestFullAccessToReminders()
    _ = try? await store.requestFullAccessToEvents()
    reminders = Self.describe(.reminder)
    calendar = Self.describe(.event)
  }

  static func describe(_ type: EKEntityType) -> String {
    switch EKEventStore.authorizationStatus(for: type) {
    case .fullAccess: "full access"
    case .writeOnly: "write only"
    case .denied: "denied"
    case .restricted: "restricted"
    case .notDetermined: "not asked yet"
    @unknown default: "unknown"
    }
  }
}
