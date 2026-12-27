import Foundation
import TaskPriorityCore

/// Writes to Reminders. EventKitBridge implements it on macOS; tests use a fake.
/// There is no delete: dropping completes the reminder (Q4).
public protocol ReminderWriter: Sendable {
  func createReminder(title: String, notes: String, listID: String) throws -> String
  func updateReminder(id: String, title: String?, notes: String?, listID: String?) throws
  func setCompleted(id: String, _ completed: Bool) throws
  /// Removes a recurring reminder's repeat rules. The reminder itself stays.
  func stopRepeating(id: String) throws
  func createList(title: String) throws -> String
}

/// The owner's answers when clarifying an inbox item (C1, flow 2).
public struct Clarification: Hashable, Sendable {
  public enum Outcome: Hashable, Sendable {
    /// A next action, in a project or an area's single actions.
    case next
    /// Waiting on someone; `followUp` is when to check.
    case waiting(who: String, followUp: Date?)
    case someday
    /// Done already (the two-minute rule).
    case done
    /// Not actionable and not worth keeping. Never hard-deleted.
    case drop
  }

  public var title: String
  public var outcome: Outcome
  public var areaID: UUID?
  public var projectID: UUID?
  public var deferUntil: Date?
  public var deadline: Date?
  public var time: Date?
  public var timedKind: TaskItem.TimedKind
  public var estimate: EstimateRange?

  public init(
    title: String, outcome: Outcome, areaID: UUID? = nil, projectID: UUID? = nil,
    deferUntil: Date? = nil, deadline: Date? = nil, time: Date? = nil,
    timedKind: TaskItem.TimedKind = .cue, estimate: EstimateRange? = nil
  ) {
    self.title = title
    self.outcome = outcome
    self.areaID = areaID
    self.projectID = projectID
    self.deferUntil = deferUntil
    self.deadline = deadline
    self.time = time
    self.timedKind = timedKind
    self.estimate = estimate
  }
}

public enum TaskServiceError: Error, Equatable, CustomStringConvertible {
  case notFound(UUID)
  case needsArea
  case feedbackUnavailable

  public var description: String {
    switch self {
    case .notFound(let id): "No task with id \(id)."
    case .needsArea: "A next action needs an area or a project."
    case .feedbackUnavailable: "Feedback needs an estimated task marked done in Tsunneko."
    }
  }
}

/// The actions the UI and the MCP server share (Q20). Every change goes through here, so both
/// behave the same and the rules (no hard deletes, Reminders as the entry store) hold everywhere.
public struct TaskService: Sendable {
  public let store: Store
  public let reminders: any ReminderWriter
  private var source: ActionSource?

  public func from(_ source: ActionSource) -> Self {
    var copy = self
    copy.source = source
    return copy
  }

  private func recordAction(_ event: HistoryRecord) throws {
    try store.record(sourced(event))
  }

  private func sourced(_ event: HistoryRecord) -> HistoryRecord {
    var event = event
    event.actionSource = source
    return event
  }

  public init(store: Store, reminders: any ReminderWriter) {
    self.store = store
    self.reminders = reminders
  }

  private func task(_ id: UUID) throws -> TaskRecord {
    guard let task = try store.task(id: id), task.deletedAt == nil else {
      throw TaskServiceError.notFound(id)
    }
    return task
  }

  // MARK: Capture (flow 1)

  /// Adds one inbox item per line, in SQLite only (Q2). Parsed hints are kept for clarifying.
  @discardableResult
  public func capture(_ text: String, calendar: Calendar, now: Date) throws -> [TaskRecord] {
    let parser = CaptureParser(
      calendar: calendar, areas: try store.areas().map(\.area),
      projects: try store.projects().map(\.project))
    var created: [TaskRecord] = []
    for parse in parser.parseList(text, now: now) {
      var record = TaskRecord(inbox: parse.title, at: now)
      record.areaId = parse.areaID
      record.projectId = parse.projectID
      record.deferUntil = parse.deferUntil
      record.time = parse.time
      record.deadline = parse.deadline
      try store.save(
        record, at: now,
        logging: [
          HistoryRecord(taskId: record.id, projectId: record.projectId, kind: .captured, at: now)
        ])
      created.append(record)
    }
    return created
  }

  // MARK: Clarify (flow 2)

  /// Applies a clarification and puts the entry in Reminders, in the list its outcome calls for.
  @discardableResult
  public func clarify(_ id: UUID, _ answer: Clarification, now: Date) throws -> TaskRecord {
    // Held until the save, so a sync pass cannot import the new reminder as a second task.
    // Released before the trailing complete or setStatus, which take it themselves.
    let record = try store.completionLock.withLock {
      var record = try task(id)
      let wasInbox = record.status == .inbox
      let project = try answer.projectID.flatMap { id in try store.projects().first { $0.id == id }
      }
      record.title = answer.title
      record.projectId = project?.id
      record.areaId = project?.areaId ?? answer.areaID ?? record.areaId
      record.deferUntil = answer.deferUntil
      record.deadline = answer.deadline
      record.time = answer.time
      record.timedKind = answer.timedKind
      record.estimateMin = answer.estimate?.min
      record.estimateLikely = answer.estimate?.likely
      record.estimateMax = answer.estimate?.max

      switch answer.outcome {
      case .next, .done, .drop:
        guard record.areaId != nil else { throw TaskServiceError.needsArea }
        record.status = .next
      case .waiting(let who, let followUp):
        record.status = .waiting
        record.waitingFor = who
        record.followUp = followUp
        // The project name goes in the notes so it shows in Reminders (C35), after the owner's.
        if let project {
          let line = "Project: \(project.name)"
          if !record.notes.components(separatedBy: "\n").contains(line) {
            record.notes = record.notes.isEmpty ? line : "\(record.notes)\n\(line)"
          }
        }
      case .someday:
        record.status = .someday
      }
      try placeReminder(&record, title: record.title, notes: record.notes, now: now)
      try store.save(
        record, at: now,
        logging: wasInbox
          ? [
            HistoryRecord(
              taskId: id, projectId: record.projectId, kind: .clarified, at: now,
              detail: record.status.rawValue)
          ] : [])
      return record
    }
    switch answer.outcome {
    case .done: return try complete(id, now: now)
    case .drop: return try setStatus(id, .dropped, now: now)
    default: return record
    }
  }

  /// Puts the task's reminder where its status and project say: created in task-priority's own
  /// list for it, or moved there when it sits in another of the app's lists. A reminder in one of
  /// the owner's lists is never moved (plan section 6); `title` and `notes` are written either way.
  func placeReminder(_ record: inout TaskRecord, title: String?, notes: String?, now: Date)
    throws
  {
    guard let reminderID = record.reminderID else {
      let listID = try appList(for: record, now: now)
      record.reminderID = try reminders.createReminder(
        title: record.title, notes: record.notes, listID: listID)
      record.listID = listID
      return
    }
    let appLists = Set(try store.appLists().map(\.listID))
    var move: String?
    if let current = record.listID, appLists.contains(current) {
      let listID = try appList(for: record, now: now)
      if listID != current { move = listID }
    }
    guard title != nil || notes != nil || move != nil else { return }
    try reminders.updateReminder(id: reminderID, title: title, notes: notes, listID: move)
    if let move { record.listID = move }
  }

  /// task-priority's own list for the task: Waiting For, Someday / Maybe, or its project's or
  /// area's list. Created on first use and recorded as the app's; the owner's lists, including
  /// those mapped to an area or project, never receive new reminders.
  func appList(for record: TaskRecord, now: Date) throws -> String {
    let kind: AppListRecord.Kind
    let owner: UUID?
    let title: String
    switch record.status {
    case .waiting: (kind, owner, title) = (.waiting, nil, "Waiting For")
    case .someday: (kind, owner, title) = (.someday, nil, "Someday / Maybe")
    default:
      if let project = try store.projects().first(where: { $0.id == record.projectId }) {
        (kind, owner, title) = (.project, project.id, project.name)
      } else if let area = try store.areas().first(where: { $0.id == record.areaId }) {
        (kind, owner, title) = (.area, area.id, area.name)
      } else {
        throw TaskServiceError.needsArea
      }
    }
    if let list = try store.appLists().first(where: { $0.kind == kind && $0.ownerId == owner }) {
      return list.listID
    }
    let listID = try reminders.createList(title: "\(title) · Tsunneko")
    try store.save(AppListRecord(listID: listID, kind: kind, ownerId: owner, at: now), at: now)
    return listID
  }

  // MARK: Engage (flow 3)

  /// Completes the task in Reminders and records the work (C19). Minutes worked use the likely
  /// estimate, since the app does not time tasks. A task already done is left alone, so a second
  /// Done (a double click, or the UI and MCP at once) is not counted twice; a routine is back to
  /// next once Reminders moves it to its next date, so each occurrence still counts.
  /// For delayed feedback, pass a fresh UUID as `completionID` and keep it with the prompt.
  @discardableResult
  public func complete(
    _ id: UUID, now: Date, feedback: EstimateFeedback? = nil, completionID: UUID = UUID()
  ) throws
    -> TaskRecord
  {
    store.completionLock.lock()
    defer { store.completionLock.unlock() }
    var record = try task(id)
    if feedback != nil && record.estimateLikely == nil {
      throw TaskServiceError.feedbackUnavailable
    }
    guard record.status != .done else { return record }
    if let deadline = record.deadline, deadline < now {
      try store.recordDeadlineMissed(task: id, project: record.projectId, deadline: deadline)
    }
    if let reminderID = record.reminderID { try reminders.setCompleted(id: reminderID, true) }
    record.status = .done
    record.snoozedUntil = nil
    try store.save(
      record, at: now,
      logging: [sourced(HistoryRecord(done: record, at: now, feedback: feedback, id: completionID))]
    )
    return record
  }

  /// Answer only the Done that presented this prompt, and only while it is still current.
  public func recordEstimateFeedback(_ feedback: EstimateFeedback, completionID: UUID) throws {
    try store.writer.write { db in
      try db.execute(
        sql: """
          UPDATE history SET feedback = ? WHERE id = ? AND id = (
            SELECT h.id FROM history h WHERE h.taskId = history.taskId
              AND h.kind IN ('done', 'reopened', 'dropped')
            ORDER BY h.at DESC, h.rowid DESC LIMIT 1
          ) AND kind = 'done' AND estimateLikely IS NOT NULL AND detail IS NULL
          """, arguments: [feedback.rawValue, completionID])
      guard db.changesCount == 1 else { throw TaskServiceError.feedbackUnavailable }
    }
  }

  /// Hides the task until `until`, with an optional ready-to-resume note (C9).
  @discardableResult
  public func snooze(_ id: UUID, until: Date, resumeNote: String? = nil, now: Date) throws
    -> TaskRecord
  {
    store.completionLock.lock()
    defer { store.completionLock.unlock() }
    var record = try task(id)
    record.snoozedUntil = until
    if let resumeNote, !resumeNote.isEmpty { record.resumeNote = resumeNote }
    try store.save(
      record, at: now,
      logging: [
        sourced(
          HistoryRecord(
            taskId: id, projectId: record.projectId, kind: .snoozed, at: now,
            detail: ISO8601DateFormatter().string(from: until)))
      ])
    return record
  }

  /// Changes status. Waiting and someday move the reminder to the app's lists for them; dropping
  /// completes it and marks it dropped (Q4); back to next moves it to its project or area list.
  /// Only reminders already in the app's lists move (see `placeReminder`).
  @discardableResult
  public func setStatus(_ id: UUID, _ status: TaskItem.Status, now: Date) throws -> TaskRecord {
    try setStatus(id, status, now: now, log: true)
  }

  /// `log: false` replaces the status row with `instead`, as a merge does.
  func setStatus(
    _ id: UUID, _ status: TaskItem.Status, now: Date, log: Bool, instead: HistoryRecord? = nil
  ) throws -> TaskRecord {
    store.completionLock.lock()
    defer { store.completionLock.unlock() }
    var record = try task(id)
    let previous = record.status
    // Setting the status a task already has changes nothing: no history row, no reminder move,
    // and closing a closed task again logs no second done or drop.
    if previous == status {
      if let instead { try store.record(instead) }
      return record
    }
    record.status = status
    let closed: Set<TaskItem.Status> = [.done, .dropped]
    // Reopening un-completes the reminder whatever the new status, or the next sync would see
    // it completed and close the task again.
    if closed.contains(previous), !closed.contains(status), let reminderID = record.reminderID {
      try reminders.setCompleted(id: reminderID, false)
    }
    switch status {
    case .waiting, .someday:
      if record.reminderID != nil {
        try placeReminder(&record, title: nil, notes: nil, now: now)
      }
    case .dropped, .done:
      if let reminderID = record.reminderID { try reminders.setCompleted(id: reminderID, true) }
    case .next:
      if record.reminderID != nil, record.areaId != nil {
        try placeReminder(&record, title: nil, notes: nil, now: now)
      }
    case .inbox:
      break
    }
    let kind: HistoryRecord.Kind =
      status == .dropped
      ? .dropped
      : closed.contains(previous) && !closed.contains(status) ? .reopened : .statusChanged
    let event =
      log
      ? sourced(
        HistoryRecord(
          taskId: id, projectId: record.projectId, kind: kind, at: now,
          detail: "\(previous.rawValue) → \(status.rawValue)")) : instead
    try store.save(record, at: now, logging: event.map { [$0] } ?? [])
    return record
  }

  /// Drops a routine for good: its reminder stops repeating and is completed, never deleted.
  /// Dropping it with `setStatus` instead skips one occurrence; it returns on its next date.
  @discardableResult
  public func stopRoutine(_ id: UUID, now: Date) throws -> TaskRecord {
    if let reminderID = try task(id).reminderID { try reminders.stopRepeating(id: reminderID) }
    return try setStatus(id, .dropped, now: now)
  }

  // MARK: Duplicates (Q15)

  /// Merges a confirmed duplicate into the task to keep: its title is added to the kept task's
  /// notes (and reminder notes), and the duplicate is dropped (its reminder completed) or, when it
  /// never reached Reminders, soft-deleted. Nothing is hard-deleted (Q4).
  @discardableResult
  public func merge(_ duplicateID: UUID, into keepID: UUID, now: Date) throws -> TaskRecord {
    let (duplicate, keep) = try store.completionLock.withLock {
      let duplicate = try task(duplicateID)
      var keep = try task(keepID)
      let line = "Merged: \(duplicate.title)"
      keep.notes = keep.notes.isEmpty ? line : "\(keep.notes)\n\(line)"
      if keep.possibleDuplicateOf == duplicateID { keep.possibleDuplicateOf = nil }
      if let reminderID = keep.reminderID {
        try reminders.updateReminder(id: reminderID, title: nil, notes: keep.notes, listID: nil)
      }
      try store.save(keep, at: now)
      return (duplicate, keep)
    }
    // The drop and its merge marker are saved together.
    let marker = HistoryRecord(
      taskId: duplicateID, projectId: duplicate.projectId, kind: .dropped, at: now,
      detail: "merged into \(keepID)")
    if duplicate.reminderID != nil {
      _ = try setStatus(duplicateID, .dropped, now: now, log: false, instead: marker)
    } else {
      try store.softDelete("task", id: duplicateID, at: now, logging: [marker])
    }
    return keep
  }

  /// Records the possible-duplicate flag, or clears it when the owner says it isn't one.
  public func flagDuplicate(_ id: UUID, of other: UUID?, now: Date) throws {
    store.completionLock.lock()
    defer { store.completionLock.unlock() }
    var record = try task(id)
    record.possibleDuplicateOf = other
    try store.save(record, at: now)
  }

  /// Records that the owner swapped to a waiting project (Q11) and returns its first eligible task.
  public func swap(to projectID: UUID, context: EngineContext) throws -> TaskItem? {
    let task = context.tasks.filter { $0.projectID == projectID && context.isEligibleNow($0) }
      .sorted(by: EngineContext.planOrder).first
    if let task {
      var event = HistoryRecord(
        taskId: task.id, projectId: projectID, kind: .swapped, at: context.now)
      if case .task(let pick) = context.nowView().decision, pick.task.id != task.id {
        event.displacedTaskId = pick.task.id
      }
      try recordAction(event)
    }
    return task
  }
}
