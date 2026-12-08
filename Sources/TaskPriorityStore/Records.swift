import Foundation
import GRDB
import TaskPriorityCore

public struct AreaRecord: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
  public static let databaseTableName = "area"
  public var id: UUID
  public var name: String
  public var kind: Area.Kind
  public var weeklyHours: Double
  /// The area's "Single actions" list in Reminders (C21).
  public var reminderListID: String?
  public var createdAt: Date
  public var updatedAt: Date
  public var deletedAt: Date?

  public init(_ area: Area, reminderListID: String? = nil, at now: Date) {
    id = area.id
    name = area.name
    kind = area.kind
    weeklyHours = area.weeklyHours
    self.reminderListID = reminderListID
    createdAt = now
    updatedAt = now
  }

  public var area: Area { Area(id: id, name: name, kind: kind, weeklyHours: weeklyHours) }
}

/// A goal (above projects). SQLite only; nothing about goals is written to Reminders.
public struct GoalRecord: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
  public static let databaseTableName = "goal"
  public var id: UUID
  public var name: String
  public var doneWhen: String
  public var why: String
  public var obstacle: String
  public var areaId: UUID
  public var horizon: Goal.Horizon
  public var targetYear: Int?
  public var status: Goal.Status
  public var closedAt: Date?
  public var createdAt: Date
  public var updatedAt: Date
  public var deletedAt: Date?

  public init(_ goal: Goal, at now: Date) {
    id = goal.id
    name = goal.name
    doneWhen = goal.doneWhen
    why = goal.why
    obstacle = goal.obstacle
    areaId = goal.areaID
    horizon = goal.horizon
    targetYear = goal.targetYear
    status = goal.status
    closedAt = goal.closedAt
    createdAt = now
    updatedAt = now
  }

  /// Copies `goal` onto this record, keeping its timestamps.
  public mutating func apply(_ goal: Goal) {
    let created = createdAt
    self = GoalRecord(goal, at: updatedAt)
    createdAt = created
  }

  public var goal: Goal {
    Goal(
      id: id, name: name, doneWhen: doneWhen, why: why, obstacle: obstacle, areaID: areaId,
      horizon: horizon, targetYear: targetYear, status: status, closedAt: closedAt)
  }
}

/// A recorded weekly check-in on a goal.
public struct GoalCheckInRecord: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
  public static let databaseTableName = "goalCheckIn"
  public var id: UUID
  public var goalId: UUID
  public var rating: GoalCheckIn.Rating
  public var note: String
  public var at: Date

  public init(_ checkIn: GoalCheckIn) {
    id = checkIn.id
    goalId = checkIn.goalID
    rating = checkIn.rating
    note = checkIn.note
    at = checkIn.at
  }

  public var checkIn: GoalCheckIn {
    GoalCheckIn(id: id, goalID: goalId, rating: rating, note: note, at: at)
  }
}

public struct ProjectRecord: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
  public static let databaseTableName = "project"
  public var id: UUID
  public var name: String
  public var areaId: UUID
  public var share: Double
  public var status: Project.Status
  public var windows: [AvailabilityWindow]
  /// The project's own list in Reminders; nil for someday projects (R2-Q2).
  public var reminderListID: String?
  public var goalId: UUID?
  public var createdAt: Date
  public var updatedAt: Date
  public var deletedAt: Date?

  public init(_ project: Project, reminderListID: String? = nil, at now: Date) {
    id = project.id
    name = project.name
    areaId = project.areaID
    share = project.share
    status = project.status
    windows = project.windows
    goalId = project.goalID
    self.reminderListID = reminderListID
    createdAt = now
    updatedAt = now
  }

  public var project: Project {
    Project(
      id: id, name: name, areaID: areaId, share: share, status: status, windows: windows,
      goalID: goalId)
  }
}

/// A task, inbox item, waiting-for or someday item. Reminders holds the entry; this row holds the rest.
public struct TaskRecord: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
  public static let databaseTableName = "task"
  public var id: UUID
  /// The reminder's `calendarItemIdentifier`; nil while the item is only in the inbox (Q2).
  public var reminderID: String?
  public var title: String
  public var notes: String
  /// nil for an inbox item that has not been clarified.
  public var areaId: UUID?
  public var projectId: UUID?
  public var status: TaskItem.Status
  public var deferUntil: Date?
  public var snoozedUntil: Date?
  public var deadline: Date?
  public var time: Date?
  public var timedKind: TaskItem.TimedKind
  public var estimateMin: Int?
  public var estimateLikely: Int?
  public var estimateMax: Int?
  public var planRank: Int?
  /// Who or what the owner is waiting for (R2-Q3).
  public var waitingFor: String?
  public var followUp: Date?
  /// A ready-to-resume note left on snooze or interruption (Leroy & Glomb).
  public var resumeNote: String?
  /// Another task this one probably duplicates, from the capture-time check (R4-Q3).
  public var possibleDuplicateOf: UUID?
  /// The last due date seen in Reminders, as a time or Not before date, so reconcile applies only
  /// changes.
  public var reminderDue: Date?
  /// The Reminders list the reminder was last seen in, by sync or by the app's own move.
  public var listID: String?
  public var orphanedAt: Date?
  public var createdAt: Date
  public var updatedAt: Date
  public var deletedAt: Date?

  public init(_ item: TaskItem, reminderID: String? = nil, notes: String = "", at now: Date) {
    id = item.id
    self.reminderID = reminderID
    title = item.title
    self.notes = notes
    areaId = item.areaID
    projectId = item.projectID
    status = item.status
    timedKind = item.timedKind
    createdAt = item.createdAt
    updatedAt = now
    apply(item)
  }

  /// Copies the engine-visible fields of `item` onto this record, keeping the extras.
  public mutating func apply(_ item: TaskItem) {
    title = item.title
    areaId = item.areaID
    projectId = item.projectID
    status = item.status
    deferUntil = item.deferUntil
    snoozedUntil = item.snoozedUntil
    deadline = item.deadline
    time = item.time
    timedKind = item.timedKind
    estimateMin = item.estimate?.min
    estimateLikely = item.estimate?.likely
    estimateMax = item.estimate?.max
    planRank = item.planRank
  }

  /// Creates an unclarified inbox item (Q2).
  public init(inbox title: String, notes: String = "", reminderID: String? = nil, at now: Date) {
    id = UUID()
    self.reminderID = reminderID
    self.title = title
    self.notes = notes
    status = .inbox
    timedKind = .cue
    createdAt = now
    updatedAt = now
  }

  /// The engine's view of this task; nil until it has an area.
  public var item: TaskItem? {
    guard let areaId else { return nil }
    var estimate: EstimateRange?
    if let min = estimateMin, let likely = estimateLikely, let max = estimateMax {
      estimate = EstimateRange(min: min, likely: likely, max: max)
    }
    return TaskItem(
      id: id, title: title, areaID: areaId, projectID: projectId, status: status,
      createdAt: createdAt, deferUntil: deferUntil, snoozedUntil: snoozedUntil,
      deadline: deadline, time: time, timedKind: timedKind, estimate: estimate,
      planRank: planRank)
  }
}

/// A Reminders list task-priority created and owns: where new reminders for an area, a project,
/// Waiting For or Someday / Maybe go. The owner's own lists are only read from (plan section 6).
public struct AppListRecord: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
  public static let databaseTableName = "appList"
  public enum Kind: String, Codable, Sendable { case area, project, someday, waiting }

  public var listID: String
  public var kind: Kind
  /// The area or project the list is for.
  public var ownerId: UUID?
  public var createdAt: Date
  public var updatedAt: Date
  public var deletedAt: Date?

  public init(listID: String, kind: Kind, ownerId: UUID? = nil, at now: Date) {
    self.listID = listID
    self.kind = kind
    self.ownerId = ownerId
    createdAt = now
    updatedAt = now
  }

  public var role: ListRole {
    switch kind {
    case .area: .area(ownerId!)
    case .project: .project(ownerId!)
    case .someday: .someday
    case .waiting: .waiting
    }
  }
}

/// What happened to a task, for "last worked", planned versus done, and pick skip rates.
public struct HistoryRecord: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
  public static let databaseTableName = "history"
  public enum Kind: String, Codable, Sendable {
    case done, worked, snoozed, statusChanged, swapped, dropped
  }

  public var id: UUID
  public var taskId: UUID?
  public var projectId: UUID?
  public var kind: Kind
  public var at: Date
  public var minutes: Int
  public var detail: String?

  public init(
    id: UUID = UUID(), taskId: UUID?, projectId: UUID?, kind: Kind, at: Date, minutes: Int = 0,
    detail: String? = nil
  ) {
    self.id = id
    self.taskId = taskId
    self.projectId = projectId
    self.kind = kind
    self.at = at
    self.minutes = minutes
    self.detail = detail
  }
}

struct OccurrenceMarkRecord: Codable, FetchableRecord, PersistableRecord {
  static let databaseTableName = "occurrenceMark"
  var seriesID: String
  var occurrenceDate: Date
  var mark: OccurrenceMark
  var updatedAt: Date
}

struct EventClassificationRecord: Codable, FetchableRecord, PersistableRecord {
  static let databaseTableName = "eventClassification"
  var seriesID: String
  var classification: EventClassification
  var title: String
  var updatedAt: Date
}

struct HolidayRecord: Codable, FetchableRecord, PersistableRecord {
  static let databaseTableName = "holiday"
  var day: Date
  var isHalf: Bool
  var updatedAt: Date
}

public struct RitualLogRecord: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
  public static let databaseTableName = "ritualLog"
  public enum Outcome: String, Codable, Sendable { case done, skipped }
  public var id: UUID
  public var kind: Ritual.Kind
  public var trigger: Date
  public var outcome: Outcome
  public var at: Date
}

extension Ritual.Kind: Codable {}
