#if canImport(EventKit)
  import EventKit
  import Foundation
  import TaskPriorityCore
  import TaskPriorityStore

  /// Keeps SQLite in line with Reminders (C22, Q9): a full reconcile on every EventKit change
  /// notification (cheap, per M0 spike 3), plus whatever timer and wake triggers the app adds.
  public final class SyncService: @unchecked Sendable {
    public struct Report: Sendable {
      public var at: Date
      public var reminders: Int
      public var result: ReconcileResult
      public var snapshot: URL?
    }

    public let bridge: EventKitBridge
    public let store: Store
    public let snapshots: SnapshotStore
    /// Roles for lists that are not an area's or project's own list: Someday, Waiting For, Rituals.
    public var specialLists: @Sendable () -> [String: ListRole]
    public var onSync: (@Sendable (Report) -> Void)?
    private var observer: NSObjectProtocol?
    private let queue = DispatchQueue(label: "task-priority.sync")
    private var running = false
    /// Set when a sync was requested while one was running; that sync then runs once more.
    private var pending = false

    public init(
      bridge: EventKitBridge, store: Store, snapshots: SnapshotStore,
      specialLists: @escaping @Sendable () -> [String: ListRole] = { [:] }
    ) {
      self.bridge = bridge
      self.store = store
      self.snapshots = snapshots
      self.specialLists = specialLists
    }

    /// Starts reconciling on every `EKEventStoreChanged`.
    public func observeChanges() {
      observer = NotificationCenter.default.addObserver(
        forName: .EKEventStoreChanged, object: bridge.store, queue: nil
      ) { [weak self] _ in
        guard let self else { return }
        Task { try? await self.syncNow() }
      }
    }

    public func roles() throws -> [String: ListRole] {
      var roles = specialLists()
      for area in try store.areas() {
        if let list = area.reminderListID { roles[list] = .area(area.id) }
      }
      for project in try store.projects() {
        if let list = project.reminderListID { roles[list] = .project(project.id) }
      }
      return roles
    }

    /// One full reconcile. Takes a snapshot first when none exists yet (first sync, C25).
    @discardableResult
    public func syncNow(now: Date = Date(), importAsNext: Set<String> = []) async throws -> Report?
    {
      guard claim() else { return nil }
      let report = try await reconcileOnce(now: now, importAsNext: importAsNext)
      while release() {
        _ = try await reconcileOnce(now: Date())
      }
      return report
    }

    private func reconcileOnce(now: Date, importAsNext: Set<String> = []) async throws -> Report {
      bridge.store.refreshSourcesIfNecessary()
      var snapshotURL: URL?
      if try snapshots.files().isEmpty {
        snapshotURL = try snapshots.write(await bridge.snapshot(reason: "first sync", at: now))
      }
      let entries = await bridge.reminderEntries()
      let projectAreas = Dictionary(
        uniqueKeysWithValues: try store.projects().map { ($0.id, $0.areaId) })
      let result = try store.reconcile(
        reminders: entries, roles: try roles(), projectAreas: projectAreas,
        importAsNext: importAsNext, now: now)
      try store.apply(result, at: now)
      let report = Report(
        at: now, reminders: entries.count, result: result, snapshot: snapshotURL)
      onSync?(report)
      return report
    }

    private func claim() -> Bool {
      queue.sync {
        if running {
          pending = true
          return false
        }
        running = true
        return true
      }
    }

    /// Ends a sync, or keeps it claimed and returns true when another pass was requested meanwhile.
    private func release() -> Bool {
      queue.sync {
        if pending {
          pending = false
          return true
        }
        running = false
        return false
      }
    }
  }
#endif
