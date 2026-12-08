import Foundation
import TaskPriorityCore

/// A reminder as read from Reminders, in plain values (the Apple layer fills it from EventKit).
public struct ReminderEntry: Hashable, Sendable {
  public var id: String
  public var listID: String
  public var title: String
  public var notes: String
  public var isCompleted: Bool
  public var completionDate: Date?
  public var due: Due?

  /// A reminder's due date as task-priority uses it.
  public enum Due: Hashable, Sendable {
    /// A due date with a time: the task's time (a cue unless it is already an appointment).
    case time(Date)
    /// A due date without a time: the task's Not before, from the start of that day. It means
    /// "available from", never a deadline; real deadlines come only from "due" at capture or clarify.
    case day(Date)

    public var date: Date {
      switch self {
      case .time(let date), .day(let date): date
      }
    }
  }

  public init(
    id: String, listID: String, title: String, notes: String = "", isCompleted: Bool = false,
    completionDate: Date? = nil, due: Due? = nil
  ) {
    self.id = id
    self.listID = listID
    self.title = title
    self.notes = notes
    self.isCompleted = isCompleted
    self.completionDate = completionDate
    self.due = due
  }
}

/// What a Reminders list stands for (C21). Lists without a role are left alone until onboarding maps them.
public enum ListRole: Hashable, Sendable {
  case area(UUID)
  case project(UUID)
  case someday
  case somedayProjects
  case waiting
  case rituals
}

/// The store changes one reconcile pass makes. Reconcile never writes to Reminders: it only
/// brings SQLite in line with what the owner did there (Q9).
public struct ReconcileResult: Hashable, Sendable {
  public var updated: [TaskRecord] = []
  public var imported: [TaskRecord] = []
  public var completed: [TaskRecord] = []
  public var reopened: [TaskRecord] = []
  public var orphaned: [TaskRecord] = []
  public var history: [HistoryRecord] = []

  public var isEmpty: Bool { updated.isEmpty && imported.isEmpty && history.isEmpty }
}

extension Store {
  /// Compares SQLite with a full read of Reminders and returns the changes, without applying them.
  ///
  /// - Title, notes and list edits made in Reminders win; a move to a project or area list moves the task.
  /// - Completed in Reminders: the task becomes done. Un-completed: it becomes a next action again.
  ///   A completed occurrence of a recurring reminder arrives as a new completed reminder; it is not
  ///   imported, because its series keeps the original identifier (M0 spike 2).
  /// - A due date set or changed in Reminders sets the task's time, or its Not before date when it
  ///   has no time. It applies only when it differs from the last one seen, so dates set in
  ///   task-priority (which are not written to Reminders) survive later passes. Removing it in
  ///   Reminders clears only the value it had set.
  /// - A recurring reminder is a routine: Done completes it, Reminders moves it to its next date
  ///   under the same identifier, and this pass reopens the task with that date, so it hides
  ///   until then.
  /// - Missing from Reminders: the row is flagged orphaned, never deleted. It clears if the reminder returns.
  /// - An open reminder unknown to SQLite in a list with a role is imported: into the inbox,
  ///   or as someday or waiting-for for those lists. The Rituals list is never imported.
  ///
  /// `importAsNext` lists import their open reminders as next actions instead of inbox items, and
  /// turn inbox items already imported from them into next actions; onboarding uses it for lists the
  /// owner has already organised (R2-Q7).
  public func reconcile(
    reminders: [ReminderEntry], roles: [String: ListRole], projectAreas: [UUID: UUID],
    importAsNext: Set<String> = [], now: Date
  ) throws -> ReconcileResult {
    var result = ReconcileResult()
    let byID = Dictionary(reminders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let known = try writer.read { try TaskRecord.fetchAll($0) }.filter { $0.deletedAt == nil }
    var knownIDs = Set<String>()

    for task in known {
      guard let reminderID = task.reminderID else { continue }
      knownIDs.insert(reminderID)
      var next = task
      guard let reminder = byID[reminderID] else {
        if task.orphanedAt == nil && task.status != .done && task.status != .dropped {
          next.orphanedAt = now
          result.orphaned.append(next)
          result.updated.append(next)
        }
        continue
      }
      next.orphanedAt = nil
      next.title = reminder.title
      next.notes = reminder.notes
      Self.applyDue(reminder.due, to: &next)
      switch roles[reminder.listID] {
      case .project(let projectID):
        next.projectId = projectID
        next.areaId = projectAreas[projectID] ?? next.areaId
      case .area(let areaID):
        next.projectId = nil
        next.areaId = areaID
      case .someday where next.status == .next || next.status == .inbox:
        next.status = .someday
      case .waiting where next.status == .next || next.status == .inbox:
        next.status = .waiting
      default:
        break
      }
      if reminder.isCompleted && next.status != .done && next.status != .dropped {
        next.status = .done
        result.completed.append(next)
        result.history.append(
          HistoryRecord(
            taskId: next.id, projectId: next.projectId, kind: .done,
            at: reminder.completionDate ?? now, detail: "completed in Reminders"))
      } else if !reminder.isCompleted && next.status == .done {
        next.status = next.areaId == nil ? .inbox : .next
        result.reopened.append(next)
      } else if next.status == .inbox && next.areaId != nil
        && importAsNext.contains(reminder.listID)
      {
        // An earlier pass (such as a sync that was already running) imported it into the inbox.
        next.status = .next
      }
      if next != task { result.updated.append(next) }
    }

    for reminder in reminders where !reminder.isCompleted && !knownIDs.contains(reminder.id) {
      guard let role = roles[reminder.listID], role != .rituals else { continue }
      var record = TaskRecord(
        inbox: reminder.title, notes: reminder.notes, reminderID: reminder.id, at: now)
      Self.applyDue(reminder.due, to: &record)
      switch role {
      case .area(let areaID):
        record.areaId = areaID
        if importAsNext.contains(reminder.listID) { record.status = .next }
      case .project(let projectID):
        record.projectId = projectID
        record.areaId = projectAreas[projectID]
        if importAsNext.contains(reminder.listID) && record.areaId != nil { record.status = .next }
      case .someday, .somedayProjects:
        record.status = .someday
      case .waiting:
        record.status = .waiting
      case .rituals:
        break
      }
      result.imported.append(record)
    }
    return result
  }

  static func applyDue(_ due: ReminderEntry.Due?, to task: inout TaskRecord) {
    guard due?.date != task.reminderDue else { return }
    if let old = task.reminderDue {
      if task.time == old { task.time = nil }
      if task.deferUntil == old { task.deferUntil = nil }
      // Date-only reminders used to set a deadline at the end of the day; drop the ones they set.
      if task.deadline == old { task.deadline = nil }
    }
    switch due {
    case .time(let date): task.time = date
    case .day(let date): task.deferUntil = date
    case nil: break
    }
    task.reminderDue = due?.date
  }

  /// Points rows at recreated reminders after a snapshot restore (M0 spike 6: restored reminders
  /// get new identifiers) and clears their orphan flag.
  public func remapReminderIDs(_ mapping: [String: String], now: Date) throws {
    try writer.write { db in
      for (old, new) in mapping {
        try db.execute(
          sql:
            "UPDATE task SET reminderID = ?, orphanedAt = NULL, updatedAt = ? WHERE reminderID = ?",
          arguments: [new, now, old])
      }
    }
  }

  /// Applies a reconcile result in one transaction.
  public func apply(_ result: ReconcileResult, at now: Date) throws {
    try writer.write { db in
      for var record in result.updated + result.imported {
        record.updatedAt = now
        try record.save(db)
      }
      for entry in result.history { try entry.insert(db) }
    }
  }
}
