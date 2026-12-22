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
  fileprivate var originals: [UUID: TaskRecord] = [:]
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
  /// - Title and notes edits made in Reminders win. Moving a reminder to another list with a role
  ///   applies that role (project, area, Someday, Waiting For); staying in a list does not, so
  ///   what the owner set in task-priority for it survives.
  /// - Completed in Reminders: the task becomes done. Un-completed: a done or dropped task becomes
  ///   a next action again (an inbox item when it has no area yet), so a drop can be undone in
  ///   Reminders (Q4; the owner decided this on 12 Dec 2026).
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
    let known = try completionLock.withLock {
      try writer.read { try TaskRecord.fetchAll($0) }
    }.filter { $0.deletedAt == nil }
    let knownIDs = Set(known.compactMap(\.reminderID))
    // Completed occurrences of recurring reminders: new identifiers, never imported (M0 spike 2).
    var copies = reminders.filter { $0.isCompleted && !knownIDs.contains($0.id) }

    for task in known {
      guard let reminderID = task.reminderID else { continue }
      var next = task
      guard let reminder = byID[reminderID] else {
        if task.orphanedAt == nil && task.status != .done && task.status != .dropped {
          next.orphanedAt = now
          result.orphaned.append(next)
          result.originals[task.id] = task
          result.updated.append(next)
        }
        continue
      }
      next.orphanedAt = nil
      next.title = reminder.title
      next.notes = reminder.notes
      // A recurring reminder that Reminders moved to its next date (its series keeps the identifier).
      let advanced =
        task.reminderDue != nil && reminder.due != nil && !reminder.isCompleted
        && !Self.isSameDue(task.reminderDue, reminder.due)
      Self.applyDue(reminder.due, to: &next)
      if advanced && task.status != .done && task.status != .dropped,
        let index = copies.firstIndex(where: {
          Self.isCompletedCopy($0, of: reminder, previousDue: task.reminderDue!)
        })
      {
        // Completed in Reminders, not in the app: record the work the app would have recorded.
        let copy = copies.remove(at: index)
        var done = HistoryRecord(
          done: task, at: copy.completionDate ?? now, detail: "completed in Reminders")
        done.timeUnknown = copy.completionDate == nil
        result.history.append(done)
      }
      // The list's role applies only when the reminder arrives in a list, so a project or status
      // set in task-priority for a reminder left in the owner's list survives later passes.
      let movedList = next.listID != reminder.listID
      next.listID = reminder.listID
      switch movedList ? roles[reminder.listID] : nil {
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
        // Counts its likely estimate, as a Done in the app does.
        var done = HistoryRecord(
          done: next, at: reminder.completionDate ?? now, detail: "completed in Reminders")
        done.timeUnknown = reminder.completionDate == nil
        result.history.append(done)
      } else if !reminder.isCompleted && (next.status == .done || next.status == .dropped) {
        // Un-completed in Reminders, or a routine dropped as "skip this time" that Reminders
        // moved to its next date: dropping is undone by reopening the reminder (Q4, OPEN-1).
        next.status = next.areaId == nil ? .inbox : .next
        result.reopened.append(next)
        // A routine moving to its next date is not a reopen; un-completing it in Reminders is,
        // and it cancels the done for stats.
        if !advanced {
          result.history.append(
            HistoryRecord(
              taskId: next.id, projectId: next.projectId, kind: .reopened, at: now,
              detail: "reopened in Reminders"))
        }
      } else if next.status == .inbox && next.areaId != nil
        && importAsNext.contains(reminder.listID)
      {
        // An earlier pass (such as a sync that was already running) imported it into the inbox.
        next.status = .next
      }
      if next != task {
        result.originals[task.id] = task
        result.updated.append(next)
      }
    }

    for reminder in reminders where !reminder.isCompleted && !knownIDs.contains(reminder.id) {
      guard let role = roles[reminder.listID], role != .rituals else { continue }
      var record = TaskRecord(
        inbox: reminder.title, notes: reminder.notes, reminderID: reminder.id, at: now)
      record.listID = reminder.listID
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
    if let old = task.reminderDue, case .day(let day) = due, isLegacyEndOfDay(old, of: day) {
      // Seen under the old rule (a deadline at the end of that day). The date has not changed,
      // so a Not before set in the app stays; only the deadline the old rule set goes.
      if task.deadline == old { task.deadline = nil }
      if task.deferUntil == nil { task.deferUntil = day }
      task.reminderDue = day
      return
    }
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

  /// Whether `stored`, the last due date seen, is the date `due` carries now, in either format.
  static func isSameDue(_ stored: Date?, _ due: ReminderEntry.Due?) -> Bool {
    if stored == due?.date { return true }
    guard let stored, case .day(let day) = due else { return false }
    return isLegacyEndOfDay(stored, of: day)
  }

  /// Whether `stored` is the end of `day` as the old rule stored it: 23, 24 or 25 hours (a
  /// daylight-saving day) less one second after its start.
  static func isLegacyEndOfDay(_ stored: Date, of day: Date) -> Bool {
    [82_799, 86_399, 89_999].contains(stored.timeIntervalSince(day))
  }

  /// Whether `copy` is the completed occurrence Reminders left when `series` moved on from
  /// `previousDue`: same title and list, and due on that date (or with no due date).
  static func isCompletedCopy(_ copy: ReminderEntry, of series: ReminderEntry, previousDue: Date)
    -> Bool
  {
    guard copy.title == series.title, copy.listID == series.listID else { return false }
    guard let due = copy.due?.date else { return true }
    return due == previousDue || isLegacyEndOfDay(previousDue, of: due)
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

  /// Applies a reconcile result in one transaction. Rows the app changed after reconcile read
  /// them are left as the app saved them, with their history entries.
  public func apply(_ result: ReconcileResult, at now: Date) throws {
    completionLock.lock()
    defer { completionLock.unlock() }
    try writer.write { db in
      var skipped = Set<UUID>()
      for var record in result.updated {
        // Two saves can share a timestamp, so updatedAt alone cannot detect a concurrent Done.
        if try TaskRecord.fetchOne(db, key: record.id) != result.originals[record.id] {
          skipped.insert(record.id)
          continue
        }
        record.updatedAt = now
        try record.save(db)
      }
      for var record in result.imported {
        record.updatedAt = now
        try record.save(db)
        try HistoryRecord(
          taskId: record.id, projectId: record.projectId, kind: .captured, at: record.createdAt,
          detail: "imported from Reminders"
        ).insertWithFacts(db)
      }
      for entry in result.history where !skipped.contains(entry.taskId ?? UUID()) {
        try entry.insertWithFacts(db)
      }
    }
  }
}
