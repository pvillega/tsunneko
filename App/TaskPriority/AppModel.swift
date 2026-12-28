import AppKit
import CoreLocation
import Foundation
import Observation
import TaskPriorityApple
import TaskPriorityCore
import TaskPriorityGuide
import TaskPriorityStore

/// App-wide state: the store, the EventKit bridge and sync (C22, Q9).
@MainActor @Observable
final class AppModel {
  /// Real EventKit, or the fake data set in Debug builds (see `DataSource`).
  let bridge: any RemindersBridge
  let calendarDaysOff: CalendarDaysOff
  let travel = TravelEstimator()
  private let location = CLLocationManager()
  let store: Store
  let sync: SyncService
  /// The actions the UI and the MCP server share (Q20).
  let service: TaskService
  let dataDirectory: URL
  var settings = AppSettings.load() {
    didSet {
      settings.save()
      achievementSettingsChanged(from: oldValue)
    }
  }
  /// The current minute, for views that cannot host a `TimelineView`, such as the menu-bar label.
  var clock = AppClock.now
  private var clockTimer: Timer?
  var lastSync: Date?
  var lastSyncSummary = "Not synced yet"
  var lastError: String?
  /// Bumped after every sync or local change so views recompute.
  var revision = 0
  var duplicateSearch = DuplicateSearch.idle
  /// The ritual whose flow is open in the Rituals window.
  var activeRitual: Ritual.Kind?
  /// What the guide says now, shown beside the menu until it is dismissed.
  var guideBubble: GuideBubble?
  /// The estimate question after a Done, when that setting is on, until answered or dismissed.
  var estimatePrompt: EstimatePrompt?
  /// A filing from the menu's inline buttons, held until Undo can no longer take it back
  /// (`AppModel.file`). Nothing is written to Reminders or the store until then.
  var pendingFiling: PendingFiling?
  /// Inbox items captured since the menu opened, for the receipt under the capture field.
  var justCaptured: [UUID] = []
  /// The last capture, while its Undo is offered (`AppModel.capture`).
  var undoableCapture: UndoableCapture?
  /// The streaks last worked out, by revision and day; see `streaks(at:)`.
  @ObservationIgnored var streakCache: (key: String, value: [Streak])?
  /// Holidays and calendar time off, by revision and day; see `daysOff(at:)`.
  @ObservationIgnored var daysOffCache: (key: String, value: [Holiday])?
  /// When the menu last opened; the guide speaks unprompted at most once per opening.
  var guideOpenedAt: Date?
  /// Whether the menu is open, so a reaction to an action elsewhere waits for the next opening.
  var guideMenuOpen = false
  /// The latest reaction to an action taken while the menu was closed, kept for the next opening.
  var guidePending: (event: GuideEvent, at: Date)?
  /// Days since the menu was last opened on an earlier day, as of the first opening today.
  var guideDaysAway: Int?
  /// Whether the menu shows the Inbox pane, so the guide doesn't nag about the inbox there.
  var inboxPaneOpen = false
  /// The last wake from sleep, so idle time doesn't count the time the Mac slept.
  var lastWake: Date?
  /// Earns achievements after each commit while they are on (`AppModel+Achievements`).
  @ObservationIgnored var achievementMonitor: AchievementMonitor?
  private var timer: Timer?
  private var started = false

  init() {
    let base = DataSource.current.dataDirectory
    try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    dataDirectory = base
    bridge = DataSource.current.makeBridge(dataDirectory: base)
    calendarDaysOff = CalendarDaysOff(bridge: bridge)
    do {
      store = try Store(path: base.appendingPathComponent("task-priority.sqlite").path)
    } catch {
      fatalError("Cannot open the database in \(base.path): \(error)")
    }
    sync = SyncService(
      bridge: bridge, store: store,
      snapshots: SnapshotStore(directory: base.appendingPathComponent("snapshots")),
      specialLists: { SpecialLists.roles() }, clock: { AppClock.now })
    service = TaskService(store: store, reminders: bridge)
    sync.onSync = { [weak self] report in
      Task { @MainActor in self?.didSync(report) }
    }
    // Ticks on each whole minute, as the panel's TimelineView does, so the menu bar and the panel
    // change their countdowns together. Repeats stay aligned to the first fire date. A clock
    // frozen by TP_NOW never ticks.
    if AppClock.fixed == nil {
      let nextMinute = Calendar.current.nextDate(
        after: Date(), matching: DateComponents(second: 0), matchingPolicy: .nextTime)!
      let timer = Timer(fire: nextMinute, interval: 60, repeats: true) { [weak self] _ in
        Task { @MainActor in self?.clock = AppClock.now }
      }
      timer.tolerance = 0.1
      // .common keeps it ticking while the menu-bar panel is open.
      RunLoop.main.add(timer, forMode: .common)
      clockTimer = timer
    } else {
      DistributedNotificationCenter.default().addObserver(
        forName: AppClock.advanceNotification, object: nil, queue: .main
      ) { [weak self] note in
        guard let minutes = (note.object as? String).flatMap(Int.init) else { return }
        MainActor.assumeIsolated {
          AppClock.advance(minutes: minutes)
          self?.clock = AppClock.now
          self?.changed()
        }
      }
    }
    if settings.achievements { startAchievements() }
    // Sync runs from launch, not only once the menu has been opened.
    Task {
      await self.start()
      if Self.setsUpSample {
        await self.setUpSample()
        // Passes merged into the setup's syncs leave different counts in the sync summary, so
        // end on one full pass that imports nothing. A plain request returns nil while a pass runs.
        for _ in 0..<100 {
          if (try? await self.sync.syncNow()) != nil { break }
          try? await Task.sleep(for: .milliseconds(100))
        }
        // UI tests wait for this file before they open the panel.
        FileManager.default.createFile(
          atPath: self.dataDirectory.appendingPathComponent("sample-ready").path, contents: nil)
      }
    }
  }

  var hasAccess: Bool { bridge.hasRemindersAccess && bridge.hasCalendarAccess }

  /// Requests access if needed, then starts the sync triggers. Safe to call more than once.
  func start() async {
    if !hasAccess {
      do { try await bridge.requestAccess() } catch { lastError = "\(error)" }
      // After a denial macOS asks no more, so the button alone would do nothing.
      if !hasAccess, lastError == nil {
        lastError = String(
          localized:
            "Tsunneko has no access to Reminders or Calendar. Turn it on in System Settings › Privacy & Security › Reminders and in › Calendars."
        )
      }
    }
    MCPEndpoint.start(self)
    guard hasAccess, !started else { return }
    started = true
    sync.observeChanges()
    timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.syncNow() }
    }
    // A filing still waiting for its Undo to expire is written before the app quits.
    NotificationCenter.default.addObserver(
      forName: NSApplication.willTerminateNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.commitFiling() }
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        self?.lastWake = AppClock.now
        self?.syncNow()
      }
    }
    // Maps travel estimates need the current location (Q6). Without it events keep Calendar's own travel time.
    if bridge is EventKitBridge { location.requestWhenInUseAuthorization() }
    syncNow()
  }

  /// Re-estimates travel for upcoming events with a location; runs after each sync.
  func refreshTravel() {
    let destinations = bridge.travelDestinations(
      in: DateInterval(start: AppClock.now, duration: 6 * 3600))
    guard !destinations.isEmpty else { return }
    let travel = travel
    Task {
      if await travel.refresh(destinations) { self.changed() }
    }
  }

  /// The engine's input for `now`: the store plus calendar events from yesterday to a week ahead.
  nonisolated func engineContext(now: Date = AppClock.now) throws -> EngineContext {
    let calendar = Calendar.current
    let settings = AppSettings.load()
    let start = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now))!
    let end = calendar.date(byAdding: .day, value: 8, to: start)!
    let events = travel.apply(to: bridge.events(in: DateInterval(start: start, end: end)))
    return try store.engineContext(
      now: now, calendar: calendar, workHours: settings.workHours, events: events,
      commitmentCalendarIDs: settings.commitmentCalendarIDs.isEmpty
        ? nil : settings.commitmentCalendarIDs)
  }

  /// Call after any local change so views recompute. It also brings the stored stats up to
  /// date, so the periods a change touched are recomputed when it happens, not when read.
  func changed() {
    try? store.refreshStats(statsConfig, now: AppClock.now)
    revision += 1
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
    recordStats(at: report.at)
    changed()
    refreshTravel()
    checkUnusedListsIfDue(now: report.at)
  }
}

/// Lists with a fixed role, chosen in Settings or onboarding. Stored as preferences (section 2).
/// Every screen names and orders these roles from `keys`.
enum SpecialLists {
  static let keys: [(key: String, role: ListRole, title: String)] = [
    ("list.someday", .someday, "Someday / Maybe"),
    ("list.somedayProjects", .somedayProjects, "Someday projects"),
    ("list.waiting", .waiting, "Waiting For"),
    ("list.rituals", .rituals, "Rituals"),
  ]

  static func title(forKey key: String) -> String {
    keys.first { $0.key == key }?.title ?? key
  }

  static func roles() -> [String: ListRole] {
    var roles: [String: ListRole] = [:]
    for entry in keys {
      if let id = UserDefaults.app.string(forKey: entry.key) { roles[id] = entry.role }
    }
    return roles
  }
}

extension [ReminderListInfo] {
  /// How every screen names these lists or calendars, by id: the title, with its account only
  /// when another one has the same title (iCloud and On My Mac).
  var displayNames: [String: String] {
    let shared = Set(Dictionary(grouping: self, by: \.title).filter { $0.value.count > 1 }.keys)
    return Dictionary(
      map { ($0.id, shared.contains($0.title) ? "\($0.title) (\($0.source))" : $0.title) }
    ) { first, _ in first }
  }
}
