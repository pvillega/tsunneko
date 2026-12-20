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

  public let bridge: any RemindersBridge
  public let store: Store
  public let snapshots: SnapshotStore
  /// Roles for the owner's lists mapped as Someday, Waiting For or Rituals.
  public var specialLists: @Sendable () -> [String: ListRole]
  public var onSync: (@Sendable (Report) -> Void)?
  /// The time a sync records when its caller passes none, such as a sync after a change notification.
  public let clock: @Sendable () -> Date
  private var observer: NSObjectProtocol?
  private let queue = DispatchQueue(label: "task-priority.sync")
  private var running = false
  /// Set when a sync was requested while one was running; that sync then runs once more.
  private var pending = false
  /// Lists to import as next actions in that pass, and the callers waiting for it.
  private var pendingImportAsNext = Set<String>()
  private var waiters: [CheckedContinuation<Report?, Error>] = []
  /// Callers of `syncNow(prepare:)` waiting for the running pass to end before they take over.
  private var holders: [CheckedContinuation<Void, Never>] = []

  public init(
    bridge: any RemindersBridge, store: Store, snapshots: SnapshotStore,
    specialLists: @escaping @Sendable () -> [String: ListRole] = { [:] },
    clock: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.bridge = bridge
    self.store = store
    self.snapshots = snapshots
    self.specialLists = specialLists
    self.clock = clock
  }

  /// Starts reconciling on every change to reminders or events.
  public func observeChanges() {
    observer = bridge.observeChanges { [weak self] in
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
    for list in try store.appLists() { roles[list.listID] = list.role }
    return roles
  }

  /// One full reconcile. Takes a snapshot first when none exists yet (first sync, C25).
  ///
  /// While a sync runs, further requests are merged into one more pass after it. A plain request
  /// returns nil at once; a request with `importAsNext` lists waits for that pass, which imports
  /// them, and returns its report. Onboarding's lists used to be lost this way when a sync
  /// triggered by a change notification was already running.
  ///
  /// `prepare` runs first, with no other pass running and none starting until this pass is done,
  /// such as onboarding saving its list roles: a pass that read them halfway imported the lists
  /// saved so far into the inbox. Passes requested meanwhile run once after this one.
  @discardableResult
  public func syncNow(
    now: Date? = nil, importAsNext: Set<String> = [],
    prepare: (@Sendable () async throws -> Void)? = nil
  ) async throws -> Report? {
    if prepare != nil {
      await claimExclusively()
    } else if importAsNext.isEmpty {
      guard claim() else { return nil }
    } else if let report = try await claimOrWait(importAsNext) {
      return report
    }
    var waiting: [CheckedContinuation<Report?, Error>] = []
    do {
      try await prepare?()
      let report = try await reconcileOnce(now: now ?? clock(), importAsNext: importAsNext)
      while let turn = release() {
        waiting = turn.waiters
        let next = try await reconcileOnce(now: clock(), importAsNext: turn.importAsNext)
        for waiter in waiting { waiter.resume(returning: next) }
        waiting = []
      }
      return report
    } catch {
      // A failed pass must not leave `running` set, or every later sync would be skipped.
      let rest = queue.sync {
        defer {
          (pending, pendingImportAsNext, waiters) = (false, [], [])
          handOff()
        }
        return waiters
      }
      for waiter in waiting + rest { waiter.resume(throwing: error) }
      throw error
    }
  }

  private func reconcileOnce(now: Date, importAsNext: Set<String> = []) async throws -> Report {
    bridge.refreshSourcesIfNecessary()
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

  /// Waits until no pass runs, then claims the sync.
  private func claimExclusively() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let claimed = queue.sync {
        if running {
          holders.append(continuation)
          return false
        }
        running = true
        return true
      }
      if claimed { continuation.resume() }
    }
  }

  /// Ends the claim, or passes it to the first caller waiting in `claimExclusively`. Call on
  /// `queue`.
  private func handOff() {
    if holders.isEmpty {
      running = false
    } else {
      holders.removeFirst().resume()
    }
  }

  /// Claims the sync and returns nil, or, when one is running, queues `importAsNext` for the pass
  /// after it and returns that pass's report.
  private func claimOrWait(_ importAsNext: Set<String>) async throws -> Report? {
    try await withCheckedThrowingContinuation { continuation in
      let claimed = queue.sync {
        if running {
          pending = true
          pendingImportAsNext.formUnion(importAsNext)
          waiters.append(continuation)
          return false
        }
        running = true
        return true
      }
      if claimed { continuation.resume(returning: nil) }
    }
  }

  /// Ends a sync, or keeps it claimed and returns what the next pass must do when another pass
  /// was requested meanwhile.
  private func release() -> (
    importAsNext: Set<String>, waiters: [CheckedContinuation<Report?, Error>]
  )? {
    queue.sync {
      guard pending else {
        handOff()
        return nil
      }
      defer { (pending, pendingImportAsNext, waiters) = (false, [], []) }
      return (pendingImportAsNext, waiters)
    }
  }
}
