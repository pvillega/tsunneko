import Foundation
import GRDB
import TaskPriorityCore

extension Schema {
  static func taskTiming(_ db: Database) throws {
    // Both sync and local edits write task rows. Only new tasks have a known initial state;
    // a transition on an older task cannot tell us how it spent the time before migration.
    try db.execute(
      sql: """
        CREATE TABLE taskStage (taskId BLOB NOT NULL, at DATETIME NOT NULL, status TEXT NOT NULL);
        CREATE INDEX taskStageByTask ON taskStage(taskId, at);
        CREATE TRIGGER initialTaskStage AFTER INSERT ON task
        BEGIN
          INSERT INTO taskStage VALUES (NEW.id, NEW.createdAt, NEW.status);
        END;
        CREATE TRIGGER changedTaskStage AFTER UPDATE OF status ON task
        WHEN OLD.status != NEW.status AND EXISTS (SELECT 1 FROM taskStage WHERE taskId = NEW.id)
        BEGIN
          INSERT INTO taskStage VALUES (NEW.id, NEW.updatedAt, NEW.status);
        END;
        """)
  }
}

extension Store {
  /// A local edit can empty and refill the inbox between two syncs. As in AppModel.inbox,
  /// orphaned reminders wait for review and are not in the inbox.
  static func sampleInbox(_ db: Database, at now: Date) throws {
    let count = try inboxCount(db)
    try sample(
      db, day: LocalDay(now, calendar: .current), metric: StatMetric.inboxSample,
      Double(count), at: now)
  }

  static func inboxCount(_ db: Database) throws -> Int {
    try Int.fetchOne(
      db,
      sql: """
        SELECT COUNT(*) FROM task WHERE status = 'inbox' AND deletedAt IS NULL AND orphanedAt IS NULL
        """)!
  }

  /// Read the whole lifetime, even for a one-day report. A Reminders completion can predate
  /// the sync that closed the task, so stop at the event itself.
  static func timing(_ db: Database, task: UUID, through end: Date) throws -> TaskTiming? {
    let statement = try db.cachedStatement(
      sql: """
        SELECT at, status FROM taskStage WHERE taskId = ? AND at <= ? ORDER BY at DESC, rowid DESC
        """)
    let stages = try Row.fetchAll(statement, arguments: [task, end])
    guard !stages.isEmpty else { return nil }
    var timing = TaskTiming()
    var until = end
    for stage in stages {
      let start: Date = stage["at"]
      let seconds = until.timeIntervalSince(start)
      switch stage["status"] as String {
      case "inbox": timing.inbox += seconds
      case "next": timing.next += seconds
      default: break
      }
      until = start
    }
    return timing
  }
}
