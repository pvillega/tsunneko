import AppKit
import Foundation
import Observation
import TaskPriorityApple
import TaskPriorityCore
import TaskPriorityStore

/// App-wide state: the store, the EventKit bridge and sync (C22, Q9).
@MainActor @Observable
final class AppModel {
  let bridge = EventKitBridge()
  let store: Store
  let sync: SyncService
  let dataDirectory: URL
  var lastSync: Date?
  var lastSyncSummary = "Not synced yet"
  var lastError: String?
  /// Bumped after every sync or local change so views recompute.
  var revision = 0
  private var timer: Timer?
  private var started = false

  init() {
    let base =
      ProcessInfo.processInfo.environment["TP_DATA_DIR"].map { URL(fileURLWithPath: $0) }
      ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("TaskPriority")
    try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    dataDirectory = base
    do {
      store = try Store(path: base.appendingPathComponent("task-priority.sqlite").path)
    } catch {
      fatalError("Cannot open the database in \(base.path): \(error)")
    }
    sync = SyncService(
      bridge: bridge, store: store,
      snapshots: SnapshotStore(directory: base.appendingPathComponent("snapshots")),
      specialLists: { SpecialLists.roles() })
    sync.onSync = { [weak self] report in
      Task { @MainActor in self?.didSync(report) }
    }
    // Sync runs from launch, not only once the menu has been opened.
    Task { await self.start() }
  }

  var hasAccess: Bool { bridge.hasRemindersAccess && bridge.hasCalendarAccess }

  /// Requests access if needed, then starts the sync triggers. Safe to call more than once.
  func start() async {
    if !hasAccess {
      do { try await bridge.requestAccess() } catch { lastError = "\(error)" }
    }
    guard hasAccess, !started else { return }
    started = true
    sync.observeChanges()
    timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.syncNow() }
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in self?.syncNow() }
    }
    syncNow()
  }

  func syncNow() {
    let sync = sync
    Task {
      do {
        try await sync.syncNow()
      } catch {
        await MainActor.run { self.lastError = "Sync failed: \(error)" }
      }
    }
  }

  private func didSync(_ report: SyncService.Report) {
    lastSync = report.at
    let r = report.result
    lastSyncSummary =
      "\(report.reminders) reminders; \(r.imported.count) imported, \(r.completed.count) completed, \(r.orphaned.count) orphaned"
    lastError = nil
    revision += 1
  }
}

/// Lists with a fixed role, chosen in Settings or onboarding. Stored as preferences (section 2).
enum SpecialLists {
  static let keys: [(key: String, role: ListRole, title: String)] = [
    ("list.someday", .someday, "Someday"),
    ("list.somedayProjects", .somedayProjects, "Someday · Projects"),
    ("list.waiting", .waiting, "Waiting For"),
    ("list.rituals", .rituals, "Rituals"),
  ]

  static func roles() -> [String: ListRole] {
    var roles: [String: ListRole] = [:]
    for entry in keys {
      if let id = UserDefaults.standard.string(forKey: entry.key) { roles[id] = entry.role }
    }
    return roles
  }
}
