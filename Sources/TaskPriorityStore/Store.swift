import Foundation
import GRDB
import TaskPriorityCore

/// The SQLite database: metadata and tracking around Reminders and Calendar (C19).
///
/// Nothing is hard-deleted: removal sets `deletedAt` (Q4, R2-Q11).
public final class Store: Sendable {
  public let writer: any DatabaseWriter

  // A Reminders write can trigger sync before the corresponding SQLite save. Keep the
  // notification's task read and any pending sync writes outside that gap.
  let completionLock = NSLock()

  /// Opens or creates the database at `path` and migrates it.
  public convenience init(path: String) throws {
    try self.init(writer: DatabasePool(path: path))
  }

  /// An in-memory database, for tests and previews.
  public static func inMemory() throws -> Store {
    try Store(writer: DatabaseQueue())
  }

  init(writer: any DatabaseWriter) throws {
    self.writer = writer
    let migrator = Schema.migrator
    // A database a newer build migrated has steps this build doesn't know; GRDB would skip them
    // and this code would read a schema it was not written for.
    if try writer.read({ try migrator.hasBeenSuperseded($0) }) { throw StoreError.newerDatabase }
    // Each step runs in its own transaction with its grdb_migrations row, and foreign keys are
    // checked before it commits, so a failed step leaves the database at the step before it.
    try migrator.migrate(writer)
  }

  // MARK: Areas, goals, projects

  public func save(_ record: AreaRecord, at now: Date) throws {
    var record = record
    record.updatedAt = now
    try writer.write { try record.save($0) }
  }

  public func areas() throws -> [AreaRecord] {
    try writer.read {
      try AreaRecord.filter(Column("deletedAt") == nil).order(Column("name")).fetchAll($0)
    }
  }

  /// Saves a goal and, in the same transaction, logs its creation or a change of status: the
  /// dated transitions that achievements count, which `closedAt` loses on a reopen.
  public func save(_ record: GoalRecord, at now: Date) throws {
    var record = record
    record.updatedAt = now
    try writer.write { db in
      let old = try GoalRecord.fetchOne(db, key: record.id)
      try record.save(db)
      var event: HistoryRecord
      if let old {
        guard old.status != record.status else { return }
        // Closing uses closedAt, the moment Stats counts; reopening has no date of its own.
        event = HistoryRecord(
          taskId: nil, projectId: nil, kind: .goalStatus,
          at: record.status == .active ? now : record.closedAt ?? now,
          detail: "\(old.status.rawValue) → \(record.status.rawValue)")
      } else {
        event = HistoryRecord(taskId: nil, projectId: nil, kind: .goalCreated, at: record.createdAt)
      }
      event.goalId = record.id
      event.areaId = record.areaId
      try event.insert(db)
    }
  }

  public func goals() throws -> [GoalRecord] {
    try writer.read {
      try GoalRecord.filter(Column("deletedAt") == nil).order(Column("createdAt")).fetchAll($0)
    }
  }

  public func record(_ checkIn: GoalCheckIn) throws {
    try writer.write { try GoalCheckInRecord(checkIn).insert($0) }
  }

  /// Every check-in, newest first.
  public func checkIns() throws -> [GoalCheckIn] {
    try writer.read {
      try GoalCheckInRecord.order(Column("at").desc).fetchAll($0).map(\.checkIn)
    }
  }

  /// Saves a project and, in the same transaction, logs a change of status.
  public func save(_ record: ProjectRecord, at now: Date) throws {
    var record = record
    record.updatedAt = now
    try writer.write { db in
      let old = try ProjectRecord.fetchOne(db, key: record.id)
      try record.save(db)
      if let old, old.status != record.status {
        try HistoryRecord(
          taskId: nil, projectId: record.id, kind: .projectStatus, at: now,
          detail: "\(old.status.rawValue) → \(record.status.rawValue)"
        ).insertWithFacts(db)
      }
    }
  }

  public func projects() throws -> [ProjectRecord] {
    try writer.read {
      try ProjectRecord.filter(Column("deletedAt") == nil).order(Column("name")).fetchAll($0)
    }
  }

  /// Soft-deletes a row of `table` (area, goal, project or task), with `history` in the same
  /// transaction.
  public func softDelete(
    _ table: String, id: UUID, at now: Date, logging history: [HistoryRecord] = []
  ) throws {
    try writer.write { db in
      try db.execute(
        sql: "UPDATE \(table) SET deletedAt = ?, updatedAt = ? WHERE id = ?",
        arguments: [now, now, id])
      if table == "task" { try Self.sampleInbox(db, at: now) }
      for entry in history { try entry.insertWithFacts(db) }
    }
  }

  // MARK: App lists

  public func save(_ record: AppListRecord, at now: Date) throws {
    var record = record
    record.updatedAt = now
    try writer.write { try record.save($0) }
  }

  /// Every list task-priority created, oldest first.
  public func appLists() throws -> [AppListRecord] {
    try writer.read {
      try AppListRecord.filter(Column("deletedAt") == nil).order(Column("createdAt"))
        .fetchAll($0)
    }
  }

  // MARK: Tasks

  /// Saves a task with the history that records the change, in one transaction, so a crash
  /// never leaves a finished task without its dated event. A clarification that empties the
  /// inbox also logs `inboxCleared`.
  public func save(_ record: TaskRecord, at now: Date, logging history: [HistoryRecord] = [])
    throws
  {
    var record = record
    record.updatedAt = now
    try writer.write { db in
      let old = try TaskRecord.fetchOne(db, key: record.id)
      let inboxBefore = try Self.inboxCount(db)
      try record.save(db)
      if old?.status == .inbox || record.status == .inbox {
        try Self.sampleInbox(db, at: now)
      }
      for entry in history { try entry.insertWithFacts(db) }
      if let clarified = history.first(where: { $0.kind == .clarified }), inboxBefore > 0,
        try Self.inboxCount(db) == 0
      {
        try HistoryRecord(
          taskId: record.id, projectId: record.projectId, kind: .inboxCleared, at: clarified.at
        ).insertWithFacts(db)
      }
    }
  }

  public func task(id: UUID) throws -> TaskRecord? {
    try writer.read { try TaskRecord.fetchOne($0, key: id) }
  }

  public func task(reminderID: String) throws -> TaskRecord? {
    try writer.read {
      try TaskRecord.filter(Column("reminderID") == reminderID).fetchOne($0)
    }
  }

  /// Tasks that are not deleted, optionally limited to some statuses, oldest first.
  public func tasks(statuses: Set<TaskItem.Status>? = nil) throws -> [TaskRecord] {
    try writer.read { db in
      var request = TaskRecord.filter(Column("deletedAt") == nil)
      if let statuses {
        request = request.filter(statuses.map(\.rawValue).contains(Column("status")))
      }
      // Tasks created together, such as one import, come back in title order, so every fresh
      // database lists them the same way; ids are random.
      return try request.order(Column("createdAt"), Column("title"), Column("id")).fetchAll(db)
    }
  }

  // MARK: History

  public func record(_ entry: HistoryRecord) throws {
    try writer.write { try entry.insertWithFacts($0) }
  }

  public func history(since: Date) throws -> [HistoryRecord] {
    try writer.read {
      try HistoryRecord.filter(Column("at") >= since).order(Column("at")).fetchAll($0)
    }
  }

  /// Done and drop rows a later reopen undid. Counts of work skip them, as stats do.
  public func undoneHistoryIDs() throws -> Set<UUID> {
    try writer.read { try Self.cancelled($0) }
  }

  /// When each project was last worked on: a task done or worked from it.
  public func lastWorked() throws -> [UUID: Date] {
    try writer.read { db in
      let undone = try Self.cancelled(db)
      var result: [UUID: Date] = [:]
      for row in try Row.fetchAll(
        db,
        sql: """
          SELECT id, projectId, at FROM history
          WHERE projectId IS NOT NULL AND kind IN ('done', 'worked')
          """)
      where !undone.contains(row["id"]) {
        let (project, at): (UUID, Date) = (row["projectId"], row["at"])
        result[project] = max(result[project] ?? at, at)
      }
      return result
    }
  }

  public func minutesWorked(since: Date) throws -> [UUID: Int] {
    try writer.read { db in
      let undone = try Self.cancelled(db)
      var result: [UUID: Int] = [:]
      for row in try Row.fetchAll(
        db,
        sql: "SELECT id, projectId, minutes FROM history WHERE projectId IS NOT NULL AND at >= ?",
        arguments: [since])
      where !undone.contains(row["id"]) {
        result[row["projectId"], default: 0] += row["minutes"] as Int
      }
      return result
    }
  }

  // MARK: Calendar metadata (C23, C27, C28)

  /// Marks an occurrence done or skipped; nil clears the mark.
  public func setMark(_ mark: OccurrenceMark?, for key: OccurrenceKey, at now: Date) throws {
    try writer.write { db in
      if let mark {
        try OccurrenceMarkRecord(
          seriesID: key.seriesID, occurrenceDate: key.occurrenceDate, mark: mark, updatedAt: now
        ).save(db)
      } else {
        _ = try OccurrenceMarkRecord.deleteOne(
          db, key: ["seriesID": key.seriesID, "occurrenceDate": key.occurrenceDate])
      }
    }
  }

  public func marks() throws -> [OccurrenceKey: OccurrenceMark] {
    try writer.read { db in
      let records = try OccurrenceMarkRecord.fetchAll(db)
      return Dictionary(
        uniqueKeysWithValues: records.map {
          (
            OccurrenceKey(externalIdentifier: $0.seriesID, occurrenceDate: $0.occurrenceDate),
            $0.mark
          )
        })
    }
  }

  public func setClassification(
    _ classification: EventClassification?, seriesID: String, title: String, at now: Date
  ) throws {
    try writer.write { db in
      if let classification {
        try EventClassificationRecord(
          seriesID: seriesID, classification: classification, title: title, updatedAt: now
        ).save(db)
      } else {
        _ = try EventClassificationRecord.deleteOne(db, key: seriesID)
      }
    }
  }

  public func classifications() throws -> [String: EventClassification] {
    try writer.read { db in
      Dictionary(
        uniqueKeysWithValues: try EventClassificationRecord.fetchAll(db).map {
          ($0.seriesID, $0.classification)
        })
    }
  }

  /// Marks `holiday.day` (normalised to the start of its day) as a holiday.
  public func setHoliday(_ holiday: Holiday, calendar: Calendar, at now: Date) throws {
    let day = calendar.startOfDay(for: holiday.day)
    try writer.write {
      try HolidayRecord(day: day, isHalf: holiday.isHalf, updatedAt: now).save($0)
    }
  }

  public func removeHoliday(on day: Date, calendar: Calendar) throws {
    let day = calendar.startOfDay(for: day)
    _ = try writer.write { try HolidayRecord.deleteOne($0, key: day) }
  }

  public func holidays() throws -> [Holiday] {
    try writer.read { db in
      try HolidayRecord.order(Column("day")).fetchAll(db).map {
        Holiday(day: $0.day, isHalf: $0.isHalf)
      }
    }
  }

  // MARK: Rituals

  public func logRitual(
    _ kind: Ritual.Kind, trigger: Date, outcome: RitualLogRecord.Outcome, at now: Date
  ) throws {
    try writer.write {
      try RitualLogRecord(kind: kind, trigger: trigger, outcome: outcome, at: now).insert($0)
      if kind == .weeklyReview && outcome == .done {
        try Self.snapshotWeeklyPlan($0, at: now)
      }
    }
  }

  /// When the owner last did or skipped `kind`, for `Ritual.dueTrigger(now:lastActed:calendar:)`.
  public func lastActed(_ kind: Ritual.Kind) throws -> Date? {
    try writer.read { db in
      try Date.fetchOne(
        db, sql: "SELECT MAX(at) FROM ritualLog WHERE kind = ?", arguments: [kind.rawValue])
    }
  }

  // MARK: Engine input

  /// Builds the engine's context from the store plus what the Apple layer and settings provide.
  public func engineContext(
    now: Date, calendar: Calendar, workHours: [AvailabilityWindow], events: [CalendarEvent],
    commitmentCalendarIDs: Set<String>? = nil, settings: EngineSettings = EngineSettings()
  ) throws -> EngineContext {
    let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
    return EngineContext(
      now: now, calendar: calendar, workHours: workHours, holidays: try holidays(),
      areas: try areas().map(\.area), projects: try projects().map(\.project),
      tasks: try tasks().filter { $0.orphanedAt == nil }.compactMap(\.item), events: events,
      commitmentCalendarIDs: commitmentCalendarIDs, marks: try marks(),
      classifications: try classifications(), lastWorked: try lastWorked(),
      minutesWorkedThisWeek: try minutesWorked(since: weekStart), settings: settings)
  }
}

public enum StoreError: Error, Equatable, CustomStringConvertible {
  /// The database was migrated by a newer version of the app.
  case newerDatabase

  public var description: String {
    switch self {
    case .newerDatabase: "The database was updated by a newer version of Tsunneko. Update the app."
    }
  }
}
