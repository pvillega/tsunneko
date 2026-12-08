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

/// Where lists with a fixed role live, and how to create missing ones.
public struct SpecialListIDs: Hashable, Sendable {
  public var someday: String?
  public var waiting: String?

  public init(someday: String? = nil, waiting: String? = nil) {
    self.someday = someday
    self.waiting = waiting
  }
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
  case needsList(String)

  public var description: String {
    switch self {
    case .notFound(let id): "No task with id \(id)."
    case .needsArea: "A next action needs an area or a project."
    case .needsList(let role): "No \(role) list is set up in Reminders yet."
    }
  }
}

/// The actions the UI and the MCP server share (Q20). Every change goes through here, so both
/// behave the same and the rules (no hard deletes, Reminders as the entry store) hold everywhere.
public struct TaskService: Sendable {
  public let store: Store
  public let reminders: any ReminderWriter
  public var specialLists: @Sendable () -> SpecialListIDs

  public init(
    store: Store, reminders: any ReminderWriter,
    specialLists: @escaping @Sendable () -> SpecialListIDs
  ) {
    self.store = store
    self.reminders = reminders
    self.specialLists = specialLists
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
      try store.save(record, at: now)
      created.append(record)
    }
    return created
  }

  // MARK: Clarify (flow 2)

  /// Applies a clarification and puts the entry in Reminders, in the list its outcome calls for.
  @discardableResult
  public func clarify(_ id: UUID, _ answer: Clarification, now: Date) throws -> TaskRecord {
    var record = try task(id)
    let project = try answer.projectID.flatMap { id in try store.projects().first { $0.id == id } }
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

    var listID: String
    switch answer.outcome {
    case .next, .done, .drop:
      guard record.areaId != nil else { throw TaskServiceError.needsArea }
      listID = try list(forProject: project?.id, area: record.areaId!, now: now)
      record.status = .next
    case .waiting(let who, let followUp):
      guard let waiting = specialLists().waiting else {
        throw TaskServiceError.needsList("Waiting For")
      }
      listID = waiting
      record.status = .waiting
      record.waitingFor = who
      record.followUp = followUp
      // The project name goes in the notes so it shows in Reminders (C35).
      if let project { record.notes = "Project: \(project.name)" }
    case .someday:
      guard let someday = specialLists().someday else {
        throw TaskServiceError.needsList("Someday / Maybe")
      }
      listID = someday
      record.status = .someday
    }

    if let reminderID = record.reminderID {
      try reminders.updateReminder(
        id: reminderID, title: record.title, notes: record.notes, listID: listID)
    } else {
      record.reminderID = try reminders.createReminder(
        title: record.title, notes: record.notes, listID: listID)
    }
    try store.save(record, at: now)
    switch answer.outcome {
    case .done: return try complete(id, now: now)
    case .drop: return try setStatus(id, .dropped, now: now)
    default: return record
    }
  }

  /// The project's list, or the area's single-actions list; created when missing.
  func list(forProject projectID: UUID?, area areaID: UUID, now: Date) throws -> String {
    if let projectID, var project = try store.projects().first(where: { $0.id == projectID }) {
      if let list = project.reminderListID { return list }
      project.reminderListID = try reminders.createList(title: project.name)
      try store.save(project, at: now)
      return project.reminderListID!
    }
    guard var area = try store.areas().first(where: { $0.id == areaID }) else {
      throw TaskServiceError.needsArea
    }
    if let list = area.reminderListID { return list }
    area.reminderListID = try reminders.createList(title: "\(area.name) · Single actions")
    try store.save(area, at: now)
    return area.reminderListID!
  }

  // MARK: Engage (flow 3)

  /// Completes the task in Reminders and records the work (C19). Minutes worked use the likely
  /// estimate, since the app does not time tasks.
  @discardableResult
  public func complete(_ id: UUID, now: Date) throws -> TaskRecord {
    var record = try task(id)
    if let reminderID = record.reminderID { try reminders.setCompleted(id: reminderID, true) }
    record.status = .done
    record.snoozedUntil = nil
    try store.save(record, at: now)
    try store.record(
      HistoryRecord(
        taskId: id, projectId: record.projectId, kind: .done, at: now,
        minutes: record.estimateLikely ?? 0))
    return record
  }

  /// Hides the task until `until`, with an optional ready-to-resume note (C9).
  @discardableResult
  public func snooze(_ id: UUID, until: Date, resumeNote: String? = nil, now: Date) throws
    -> TaskRecord
  {
    var record = try task(id)
    record.snoozedUntil = until
    if let resumeNote, !resumeNote.isEmpty { record.resumeNote = resumeNote }
    try store.save(record, at: now)
    try store.record(
      HistoryRecord(
        taskId: id, projectId: record.projectId, kind: .snoozed, at: now,
        detail: ISO8601DateFormatter().string(from: until)))
    return record
  }

  /// Changes status. Waiting and someday move the reminder to those lists; dropping completes it
  /// and marks it dropped (Q4); back to next moves it to its project or area list.
  @discardableResult
  public func setStatus(_ id: UUID, _ status: TaskItem.Status, now: Date) throws -> TaskRecord {
    var record = try task(id)
    let previous = record.status
    switch status {
    case .waiting:
      guard let list = specialLists().waiting else {
        throw TaskServiceError.needsList("Waiting For")
      }
      if let reminderID = record.reminderID {
        try reminders.updateReminder(id: reminderID, title: nil, notes: nil, listID: list)
      }
    case .someday:
      guard let list = specialLists().someday else {
        throw TaskServiceError.needsList("Someday / Maybe")
      }
      if let reminderID = record.reminderID {
        try reminders.updateReminder(id: reminderID, title: nil, notes: nil, listID: list)
      }
    case .dropped, .done:
      if let reminderID = record.reminderID { try reminders.setCompleted(id: reminderID, true) }
    case .next:
      if let reminderID = record.reminderID, let area = record.areaId {
        if previous == .done || previous == .dropped {
          try reminders.setCompleted(id: reminderID, false)
        }
        let list = try list(forProject: record.projectId, area: area, now: now)
        try reminders.updateReminder(id: reminderID, title: nil, notes: nil, listID: list)
      }
    case .inbox:
      break
    }
    record.status = status
    try store.save(record, at: now)
    try store.record(
      HistoryRecord(
        taskId: id, projectId: record.projectId,
        kind: status == .dropped ? .dropped : .statusChanged,
        at: now, detail: "\(previous.rawValue) → \(status.rawValue)"))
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
    let duplicate = try task(duplicateID)
    var keep = try task(keepID)
    let line = "Merged: \(duplicate.title)"
    keep.notes = keep.notes.isEmpty ? line : "\(keep.notes)\n\(line)"
    if keep.possibleDuplicateOf == duplicateID { keep.possibleDuplicateOf = nil }
    if let reminderID = keep.reminderID {
      try reminders.updateReminder(id: reminderID, title: nil, notes: keep.notes, listID: nil)
    }
    try store.save(keep, at: now)
    if duplicate.reminderID != nil {
      try setStatus(duplicateID, .dropped, now: now)
    } else {
      try store.softDelete("task", id: duplicateID, at: now)
    }
    try store.record(
      HistoryRecord(
        taskId: duplicateID, projectId: duplicate.projectId, kind: .dropped, at: now,
        detail: "merged into \(keepID)"))
    return keep
  }

  /// Records the possible-duplicate flag, or clears it when the owner says it isn't one.
  public func flagDuplicate(_ id: UUID, of other: UUID?, now: Date) throws {
    var record = try task(id)
    record.possibleDuplicateOf = other
    try store.save(record, at: now)
  }

  /// Records that the owner swapped to a waiting project (Q11) and returns its first eligible task.
  public func swap(to projectID: UUID, context: EngineContext) throws -> TaskItem? {
    let task = context.tasks.filter { $0.projectID == projectID && context.isEligibleNow($0) }
      .sorted(by: EngineContext.planOrder).first
    if let task {
      try store.record(
        HistoryRecord(taskId: task.id, projectId: projectID, kind: .swapped, at: context.now))
    }
    return task
  }
}
