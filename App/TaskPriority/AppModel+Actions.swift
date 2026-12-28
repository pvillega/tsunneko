import AppKit
import Foundation
import SwiftUI
import TaskPriorityApple
import TaskPriorityCore
import TaskPriorityGuide
import TaskPriorityStore

/// UI actions. Each goes through `TaskService`, then bumps `revision` so views recompute.
extension AppModel {
  func perform(_ action: () throws -> Void) {
    do {
      try action()
      lastError = nil
    } catch {
      lastError = "\(error)"
    }
    changed()
  }

  func nowView(at now: Date) -> NowView? {
    _ = revision
    return try? engineContext(now: now).nowView()
  }

  func todayView(at now: Date) -> TodayView? {
    _ = revision
    return try? engineContext(now: now).todayView(tasksPerProject: settings.tasksPerProjectInToday)
  }

  func timeline(at now: Date) -> DayTimeline? {
    _ = revision
    return try? engineContext(now: now).dayTimeline()
  }

  func record(_ id: UUID) -> TaskRecord? { try? store.task(id: id) }

  var inbox: [TaskRecord] {
    _ = revision
    // Orphans (deleted or moved away in Reminders) wait for the Weekly Review instead, and an
    // item filed from the menu leaves at once, while its Undo still holds the write back.
    let filing = Set(pendingFiling?.answers.map(\.task) ?? [])
    return ((try? store.tasks(statuses: [.inbox])) ?? []).filter {
      $0.orphanedAt == nil && !filing.contains($0.id)
    }
  }

  /// In the order they were created, so the areas editor and every area picker list them the
  /// same way, and a row doesn't jump while its name is edited.
  var areas: [AreaRecord] {
    _ = revision
    return ((try? store.areas()) ?? []).sorted { $0.createdAt < $1.createdAt }
  }

  var projects: [ProjectRecord] {
    _ = revision
    return (try? store.projects()) ?? []
  }

  func capture(_ text: String) {
    commitFiling()
    var created: [TaskRecord] = []
    perform { created = try service.capture(text, calendar: .current, now: AppClock.now) }
    justCaptured = created.map(\.id)
    if !created.isEmpty {
      let capture = UndoableCapture(tasks: created.map(\.id))
      undoableCapture = capture
      Task { [weak self] in
        try? await Task.sleep(for: .seconds(Self.undoSeconds))
        if self?.undoableCapture?.id == capture.id { self?.undoableCapture = nil }
      }
    }
    checkDuplicates(created)
  }

  /// Takes back the last capture: its inbox items are soft-deleted, like every delete in the
  /// app. Its "captured" history stays, so the stats still count it (owner, 28 Dec 2026).
  func undoCapture() {
    guard let capture = undoableCapture else { return }
    undoableCapture = nil
    justCaptured.removeAll { capture.tasks.contains($0) }
    perform {
      for id in capture.tasks { try store.softDelete("task", id: id, at: AppClock.now) }
    }
  }

  /// How long Undo can take back a filing made with the menu's inline buttons.
  static let undoSeconds: Double = 8

  /// Files inbox items from the menu's inline buttons. The write waits `undoSeconds`, or until
  /// the next filing or capture, the menu closing or the app quitting, so Undo only has to drop
  /// it: nothing reaches Reminders, the history or the stats before then.
  func file(_ answers: [(task: UUID, answer: Clarification)], summary: String) {
    commitFiling()
    undoableCapture = nil
    let filed = Set(answers.map(\.task))
    justCaptured.removeAll { filed.contains($0) }
    let filing = PendingFiling(answers: answers, summary: summary)
    pendingFiling = filing
    AccessibilityNotification.Announcement(summary).post()
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(Self.undoSeconds))
      if self?.pendingFiling?.id == filing.id { self?.commitFiling() }
    }
  }

  /// Takes back the filing Undo offers; its items stay in the inbox as they were.
  func undoFiling() { pendingFiling = nil }

  /// Writes the filing Undo was holding, if any. A failure leaves the item in the inbox and
  /// shows the error, as Save in the Clarify form does.
  func commitFiling() {
    guard let filing = pendingFiling else { return }
    pendingFiling = nil
    for (id, answer) in filing.answers { clarify(id, answer) }
  }

  /// The inline answer for an inbox item: `outcome` and where it belongs, keeping the dates and
  /// estimate it already has from capture or Reminders.
  static func answer(
    for record: TaskRecord, title: String? = nil, outcome: Clarification.Outcome,
    areaID: UUID? = nil, projectID: UUID? = nil
  ) -> Clarification {
    let estimate = record.estimateMin.flatMap { min in
      record.estimateLikely.flatMap { likely in
        record.estimateMax.map { EstimateRange(min: min, likely: likely, max: $0) }
      }
    }
    return Clarification(
      title: title ?? record.title, outcome: outcome, areaID: areaID ?? record.areaId,
      projectID: projectID ?? record.projectId, deferUntil: record.deferUntil,
      deadline: record.deadline, time: record.time, timedKind: record.timedKind,
      estimate: estimate)
  }

  /// `completionID` names the Done, so an estimate answered later goes to this one only.
  func complete(_ id: UUID, completionID: UUID = UUID(), source: ActionSource = .review) {
    perform { try service.from(source).complete(id, now: AppClock.now, completionID: completionID) }
  }

  func snooze(_ id: UUID, _ preset: SnoozePreset, note: String?) {
    let until = preset.until(
      from: AppClock.now, calendar: .current, morningMinute: settings.workStartMinute)
    perform { try service.from(.now).snooze(id, until: until, resumeNote: note, now: AppClock.now) }
  }

  func setStatus(_ id: UUID, _ status: TaskItem.Status, source: ActionSource = .now) {
    perform { try service.from(source).setStatus(id, status, now: AppClock.now) }
  }

  /// Whether the task's reminder repeats in Reminders.
  func isRoutine(_ id: UUID) -> Bool {
    guard let reminderID = record(id)?.reminderID else { return false }
    return bridge.isRepeating(id: reminderID)
  }

  /// Every Drop button. A routine asks first: skip this occurrence, or stop it repeating.
  func drop(_ id: UUID, source: ActionSource = .now) {
    let task = record(id)
    let skip = {
      self.setStatus(id, .dropped, source: source)
      if self.lastError == nil, let task {
        self.guideReact(
          .dropped(GuideTask(id: id.uuidString, title: task.title), createdAt: task.createdAt))
      }
    }
    guard isRoutine(id) else { return skip() }
    let alert = NSAlert()
    alert.messageText = String(localized: "Drop a routine")
    alert.informativeText = String(
      localized:
        "Skip this time completes this occurrence; the task comes back on its next date. Stop repeating removes the repeat in Reminders and completes the reminder. Nothing is deleted."
    )
    alert.addButton(withTitle: String(localized: "Skip this time"))
    alert.addButton(withTitle: String(localized: "Stop repeating"))
    alert.addButton(withTitle: String(localized: "Cancel"))
    let answer = { (response: NSApplication.ModalResponse) in
      switch response {
      case .alertFirstButtonReturn: skip()
      case .alertSecondButtonReturn:
        self.perform { try self.service.from(source).stopRoutine(id, now: AppClock.now) }
      default: break
      }
    }
    // A sheet on the window the Drop came from: a free alert would open behind the menu-bar window.
    if let window = NSApp.keyWindow {
      alert.beginSheetModal(for: window, completionHandler: answer)
    } else {
      answer(alert.runModal())
    }
  }

  func clarify(_ id: UUID, _ answer: Clarification) {
    perform { try service.from(.inbox).clarify(id, answer, now: AppClock.now) }
    if lastError == nil { guideReact(.clarified) }
  }

  /// Swap to a project behind its share: its first eligible task jumps to the front of the plan.
  func swap(to projectID: UUID, source: ActionSource = .now) {
    perform {
      let context = try engineContext()
      guard let task = try service.from(source).swap(to: projectID, context: context),
        var record = try store.task(id: task.id)
      else { return }
      let lowest = context.tasks.compactMap(\.planRank).min() ?? 0
      record.planRank = lowest - 1
      try store.save(record, at: AppClock.now)
    }
    if lastError == nil, let name = projects.first(where: { $0.id == projectID })?.name {
      guideReact(.swapped(projectID: projectID.uuidString, name: name))
    }
  }

  func mark(_ event: CalendarEvent, _ mark: OccurrenceMark?) {
    perform { try store.setMark(mark, for: event.key, at: AppClock.now) }
  }

  func saveArea(_ area: AreaRecord) { perform { try store.save(area, at: AppClock.now) } }
  func saveProject(_ project: ProjectRecord) {
    perform { try store.save(project, at: AppClock.now) }
  }
  func deleteProject(_ id: UUID) {
    perform { try store.softDelete("project", id: id, at: AppClock.now) }
  }
}

/// What one snapshot restore did, shown in Settings → Snapshots.
struct RestoreSummary: Equatable {
  var snapshot: String
  var restored: [EventKitBridge.RestoreResult.Restored] = []
  var listsCreated: [String] = []
  var recurrenceDropped: [String] = []
  var error: String?
}

extension AppModel {
  /// Restore drill (C25): recreates reminders missing since `snapshotURL` and remaps SQLite rows.
  func restore(from snapshotURL: URL) async -> RestoreSummary {
    var summary = RestoreSummary(snapshot: snapshotURL.lastPathComponent)
    do {
      let snapshot = try sync.snapshots.read(snapshotURL)
      // Recreate and remap while holding the sync, so no pass imports the recreated reminders
      // as new tasks before their rows point at them (SyncService.syncNow).
      nonisolated(unsafe) var restored: ReminderRestoreResult?
      try await sync.syncNow(now: AppClock.now) { @MainActor in
        let result = try self.bridge.restoreMissing(from: snapshot)
        try self.store.remapReminderIDs(result.mapping, now: AppClock.now)
        restored = result
      }
      if let result = restored {
        summary.restored = result.restored
        summary.listsCreated = result.listsCreated
        summary.recurrenceDropped = result.recurrenceDropped
      }
      changed()
    } catch {
      summary.error = "\(error)"
    }
    return summary
  }
}

/// A filing from the menu's inline buttons that Undo can still take back.
struct PendingFiling: Identifiable {
  let id = UUID()
  let answers: [(task: UUID, answer: Clarification)]
  /// What the notice says, such as "Someday · Someday / Maybe".
  let summary: String
}

/// A capture that Undo can still take back.
struct UndoableCapture: Identifiable {
  let id = UUID()
  let tasks: [UUID]
}
