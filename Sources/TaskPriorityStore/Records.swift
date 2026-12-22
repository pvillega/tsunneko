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
  public var utcOffset: Int?

  public init(_ checkIn: GoalCheckIn) {
    id = checkIn.id
    goalId = checkIn.goalID
    rating = checkIn.rating
    note = checkIn.note
    at = checkIn.at
    utcOffset = TimeZone.current.secondsFromGMT(for: checkIn.at)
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

/// What happened, for "last worked", the guide and stats. Only Done feedback can change. Each row
/// keeps the facts as they were at that moment (project, area, goal, UTC offset), because the
/// task, project and settings rows get overwritten.
public struct HistoryRecord: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
  public static let databaseTableName = "history"
  public enum Kind: String, Codable, Sendable {
    case done, worked, snoozed, statusChanged, swapped, dropped
    /// A done or dropped task brought back; it cancels the latest done or drop for stats.
    case reopened
    case captured, clarified
    /// Now showed this task to the owner (detail: the pick reason). At most once a day per task.
    case pickShown
    /// The task was in the day's plan when Daily planning was done.
    case planned
    /// Weekly Review finished. Detail holds next week's ordered task IDs, including an empty list.
    case weeklyPlan
    /// Logged once, at the deadline or appointment time, when it passed with the task still open.
    case deadlineMissed, appointmentMissed
    /// A project started or stopped starving (Q11). A recovery's `causeId` names the work that
    /// caused it, when that work alone did.
    case projectStarving, projectRecovered
    /// Clarifying took the inbox from nonempty to empty; logged with the clarification.
    case inboxCleared
    /// A project's or goal's status changed (detail: `active → done`), logged with the save.
    case projectStatus, goalStatus
    /// A goal saved for the first time, at its creation time.
    case goalCreated
  }

  public var id: UUID
  public var taskId: UUID?
  public var projectId: UUID?
  public var kind: Kind
  public var at: Date
  public var minutes: Int
  /// Done snapshot. Unlike minutes, nil distinguishes no estimate from a real zero.
  public var estimateLikely: Int?
  public var estimateWidth: Int?
  public var feedback: EstimateFeedback?
  public var appointmentOnDay: Bool?
  public var actionSource: ActionSource?
  /// A swap's taskId is the destination. Only the displaced task counts as swapped away.
  public var displacedTaskId: UUID?
  public var detail: String?
  /// A done row whose time is a sync's, because Reminders gave no completion date.
  public var timeUnknown: Bool?
  /// A done row's occurrence: the routine's due date as ISO 8601, "" for a task without one.
  public var occurrence: String?
  /// A recovery's cause: the done or worked row that brought the project out of starvation.
  public var causeId: UUID?
  /// Seconds from UTC where it happened, so the event stays on its local day after travel.
  public var utcOffset: Int?
  /// The task's area and the project's goal at that moment; filled in when the row is written.
  public var areaId: UUID?
  public var goalId: UUID?

  public init(
    id: UUID = UUID(), taskId: UUID?, projectId: UUID?, kind: Kind, at: Date, minutes: Int = 0,
    detail: String? = nil, utcOffset: Int? = nil
  ) {
    self.id = id
    self.taskId = taskId
    self.projectId = projectId
    self.kind = kind
    self.at = at
    self.minutes = minutes
    self.detail = detail
    self.utcOffset = utcOffset ?? TimeZone.current.secondsFromGMT(for: at)
  }

  init(
    done task: TaskRecord, at: Date, feedback: EstimateFeedback? = nil, detail: String? = nil,
    id: UUID = UUID()
  ) {
    self.init(
      id: id, taskId: task.id, projectId: task.projectId, kind: .done, at: at,
      minutes: task.estimateLikely ?? 0, detail: detail)
    estimateLikely = task.estimateLikely
    if let min = task.estimateMin, let max = task.estimateMax { estimateWidth = max - min }
    self.feedback = feedback
    occurrence = task.reminderDue.map { ISO8601DateFormatter().string(from: $0) } ?? ""
    appointmentOnDay =
      task.timedKind == .appointment
      && task.time.map { Calendar.current.isDate($0, inSameDayAs: at) } == true
  }

  /// Inserts the row, first filling in the area and goal from the task and project as they are now.
  func insertWithFacts(_ db: Database) throws {
    var row = self
    if row.areaId == nil, let taskId {
      row.areaId = try UUID.fetchOne(
        db, sql: "SELECT areaId FROM task WHERE id = ?", arguments: [taskId])
    }
    if let projectId {
      if row.areaId == nil {
        row.areaId = try UUID.fetchOne(
          db, sql: "SELECT areaId FROM project WHERE id = ?", arguments: [projectId])
      }
      if row.goalId == nil {
        row.goalId = try UUID.fetchOne(
          db, sql: "SELECT goalId FROM project WHERE id = ?", arguments: [projectId])
      }
    }
    try row.insert(db)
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
  /// `expired`: the banner's time ran out with nothing done (logged by the stats tick).
  public enum Outcome: String, Codable, Sendable { case done, skipped, expired }
  public var id: UUID
  public var kind: Ritual.Kind
  public var trigger: Date
  public var outcome: Outcome
  public var at: Date
  public var utcOffset: Int?

  public init(id: UUID = UUID(), kind: Ritual.Kind, trigger: Date, outcome: Outcome, at: Date) {
    self.id = id
    self.kind = kind
    self.trigger = trigger
    self.outcome = outcome
    self.at = at
    utcOffset = TimeZone.current.secondsFromGMT(for: at)
  }
}

extension Ritual.Kind: Codable {}
