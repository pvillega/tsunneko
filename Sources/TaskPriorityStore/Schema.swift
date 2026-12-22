import Foundation
import GRDB

/// SQLite schema. Rules from R2-Q11 so v2 sync stays cheap: UUID keys, soft deletes
/// (`deletedAt`), and `updatedAt` on every row that can change.
enum Schema {
  static var migrator: DatabaseMigrator {
    var migrator = DatabaseMigrator()
    migrator.registerMigration("v1") { db in
      try db.create(table: "area") { t in
        t.primaryKey("id", .blob)
        t.column("name", .text).notNull()
        t.column("kind", .text).notNull()
        t.column("weeklyHours", .double).notNull()
        t.column("reminderListID", .text)
        timestamps(t)
      }
      try db.create(table: "mission") { t in
        t.primaryKey("id", .blob)
        t.column("name", .text).notNull()
        t.belongsTo("area").notNull()
        timestamps(t)
      }
      try db.create(table: "project") { t in
        t.primaryKey("id", .blob)
        t.column("name", .text).notNull()
        t.belongsTo("area").notNull()
        t.column("share", .double).notNull()
        t.column("status", .text).notNull()
        t.column("windows", .jsonText).notNull()
        t.column("reminderListID", .text)
        timestamps(t)
      }
      try db.create(table: "task") { t in
        t.primaryKey("id", .blob)
        // nil while the task is still in the SQLite-only inbox (Q2).
        t.column("reminderID", .text).unique()
        t.column("title", .text).notNull()
        t.column("notes", .text).notNull().defaults(to: "")
        // nil for inbox items that are not clarified yet.
        t.belongsTo("area")
        t.belongsTo("project")
        t.column("status", .text).notNull()
        t.column("deferUntil", .datetime)
        t.column("snoozedUntil", .datetime)
        t.column("deadline", .datetime)
        t.column("time", .datetime)
        t.column("timedKind", .text).notNull()
        t.column("estimateMin", .integer)
        t.column("estimateLikely", .integer)
        t.column("estimateMax", .integer)
        t.column("planRank", .integer)
        t.column("waitingFor", .text)
        t.column("followUp", .datetime)
        t.column("resumeNote", .text)
        // Set when reconcile finds the reminder edited away or deleted in Reminders (Q9).
        t.column("orphanedAt", .datetime)
        t.column("createdAt", .datetime).notNull()
        t.column("updatedAt", .datetime).notNull()
        t.column("deletedAt", .datetime)
      }
      try db.create(table: "history") { t in
        t.primaryKey("id", .blob)
        t.belongsTo("task")
        t.belongsTo("project")
        t.column("kind", .text).notNull()
        t.column("at", .datetime).notNull().indexed()
        t.column("minutes", .integer).notNull().defaults(to: 0)
        t.column("detail", .text)
      }
      try db.create(table: "occurrenceMark") { t in
        t.column("seriesID", .text).notNull()
        t.column("occurrenceDate", .datetime).notNull()
        t.column("mark", .text).notNull()
        t.column("updatedAt", .datetime).notNull()
        t.primaryKey(["seriesID", "occurrenceDate"])
      }
      try db.create(table: "eventClassification") { t in
        t.primaryKey("seriesID", .text)
        t.column("classification", .text).notNull()
        t.column("title", .text).notNull()
        t.column("updatedAt", .datetime).notNull()
      }
      try db.create(table: "holiday") { t in
        t.primaryKey("day", .datetime)
        t.column("isHalf", .boolean).notNull()
        t.column("updatedAt", .datetime).notNull()
      }
      try db.create(table: "ritualLog") { t in
        t.primaryKey("id", .blob)
        t.column("kind", .text).notNull()
        t.column("trigger", .datetime).notNull()
        t.column("outcome", .text).notNull()
        t.column("at", .datetime).notNull()
      }
    }
    migrator.registerMigration("v2: possible duplicates") { db in
      try db.alter(table: "task") { t in
        // Set by the duplicate check at capture (R4-Q3); cleared when the owner decides.
        t.add(column: "possibleDuplicateOf", .blob).references("task")
      }
    }
    migrator.registerMigration("v3: reminder due dates") { db in
      try db.alter(table: "task") { t in t.add(column: "reminderDue", .datetime) }
    }
    migrator.registerMigration("v4: app lists") { db in
      // Lists task-priority created for new tasks; the owner's lists are never in here.
      try db.create(table: "appList") { t in
        t.primaryKey("listID", .text)
        t.column("kind", .text).notNull()
        t.column("ownerId", .blob)
        timestamps(t)
      }
      // The list each reminder was last seen in, so list membership applies only on a change.
      try db.alter(table: "task") { t in t.add(column: "listID", .text) }
    }
    migrator.registerMigration("v5: goals") { db in
      try db.create(table: "goal") { t in
        t.primaryKey("id", .blob)
        t.column("name", .text).notNull()
        t.column("doneWhen", .text).notNull().defaults(to: "")
        t.column("why", .text).notNull().defaults(to: "")
        t.column("obstacle", .text).notNull().defaults(to: "")
        t.belongsTo("area").notNull()
        t.column("horizon", .text).notNull()
        t.column("targetYear", .integer)
        t.column("status", .text).notNull()
        t.column("closedAt", .datetime)
        timestamps(t)
      }
      try db.create(table: "goalCheckIn") { t in
        t.primaryKey("id", .blob)
        t.belongsTo("goal").notNull()
        t.column("rating", .text).notNull()
        t.column("note", .text).notNull().defaults(to: "")
        t.column("at", .datetime).notNull().indexed()
      }
      try db.alter(table: "project") { t in t.add(column: "goalId", .blob).references("goal") }
      // Goals replace missions, which no screen created; carry any rows over, then retire the table.
      try db.execute(
        sql: """
          INSERT INTO goal (id, name, areaId, horizon, status, createdAt, updatedAt, deletedAt)
          SELECT id, name, areaId, 'thisYear', 'active', createdAt, updatedAt, deletedAt FROM mission
          """)
      try db.drop(table: "mission")
    }
    migrator.registerMigration("v6: stats") { db in
      try db.alter(table: "history") { t in
        t.add(column: "utcOffset", .integer)
        t.add(column: "areaId", .blob)
        t.add(column: "goalId", .blob)
      }
      try db.alter(table: "ritualLog") { t in t.add(column: "utcOffset", .integer) }
      try db.alter(table: "goalCheckIn") { t in t.add(column: "utcOffset", .integer) }
      // Derived cache: safe to delete, rebuilt from the log; never synced in v2.
      try db.create(table: "statBucket") { t in
        t.column("period", .text).notNull()
        // Local date of the period's first day, such as 2026-12-07.
        t.column("start", .text).notNull()
        t.column("metric", .text).notNull()
        t.column("groupKind", .text).notNull()
        // Empty for the "all" group, so it can be part of the key.
        t.column("groupId", .blob).notNull().defaults(to: Data())
        // NULL means no data, which is not 0.
        t.column("value", .double)
        t.column("partial", .boolean).notNull()
        t.primaryKey(["period", "start", "metric", "groupKind", "groupId"])
      }
      // Values that cannot be recomputed later, such as the inbox size; one per local day.
      try db.create(table: "statSample") { t in
        t.column("day", .text).notNull()
        t.column("metric", .text).notNull()
        t.column("value", .double).notNull()
        t.column("takenAt", .datetime).notNull()
        t.primaryKey(["day", "metric"])
      }
      try db.create(table: "statMeta") { t in
        t.primaryKey("key", .text)
        t.column("value", .text).notNull()
      }
      // Instants (or local days) whose periods need recomputing. Triggers fill it in the same
      // transaction as the change, so no writer can forget; reading stats recomputes and clears it.
      try db.create(table: "statDirty") { t in
        t.column("at", .datetime)
        t.column("day", .text)
      }
      let dirty: [(table: String, event: String, at: String)] = [
        ("history", "INSERT", "NEW.at"), ("history", "DELETE", "OLD.at"),
        ("ritualLog", "INSERT", "NEW.at"), ("goalCheckIn", "INSERT", "NEW.at"),
        ("occurrenceMark", "INSERT", "NEW.occurrenceDate"),
        ("occurrenceMark", "UPDATE", "NEW.occurrenceDate"),
        ("occurrenceMark", "DELETE", "OLD.occurrenceDate"),
        ("holiday", "INSERT", "NEW.day"), ("holiday", "UPDATE", "NEW.day"),
        ("holiday", "DELETE", "OLD.day"),
      ]
      for (index, item) in dirty.enumerated() {
        try db.execute(
          sql: """
            CREATE TRIGGER statDirty_\(item.table)_\(index) AFTER \(item.event) ON \(item.table)
            BEGIN INSERT INTO statDirty (at) VALUES (\(item.at)); END
            """)
      }
      try db.execute(
        sql: """
          CREATE TRIGGER statDirty_reopened AFTER INSERT ON history WHEN NEW.kind = 'reopened'
          BEGIN
            INSERT INTO statDirty (at) SELECT MAX(at) FROM history
            WHERE taskId = NEW.taskId AND kind IN ('done', 'dropped') AND at <= NEW.at;
          END;
          CREATE TRIGGER statDirty_goal_insert AFTER INSERT ON goal WHEN NEW.closedAt IS NOT NULL
          BEGIN INSERT INTO statDirty (at) VALUES (NEW.closedAt); END;
          CREATE TRIGGER statDirty_goal_update AFTER UPDATE ON goal
          BEGIN
            INSERT INTO statDirty (at) SELECT OLD.closedAt WHERE OLD.closedAt IS NOT NULL;
            INSERT INTO statDirty (at) SELECT NEW.closedAt WHERE NEW.closedAt IS NOT NULL;
          END;
          CREATE TRIGGER statDirty_sample AFTER INSERT ON statSample
          BEGIN INSERT INTO statDirty (day) VALUES (NEW.day); END;
          CREATE TRIGGER statDirty_sample_update AFTER UPDATE ON statSample
          BEGIN INSERT INTO statDirty (day) VALUES (NEW.day); END;
          """)
      // Captures were never logged, but each task's creation time is one, so backfill them.
      try db.execute(
        sql: """
          INSERT INTO history (id, taskId, projectId, kind, at, minutes, detail, areaId)
          SELECT randomblob(16), id, projectId, 'captured', createdAt, 0, 'backfilled', areaId
          FROM task WHERE deletedAt IS NULL
          """)
      // Events that only exist from now on start their data here.
      try db.execute(
        sql: "INSERT INTO statMeta (key, value) VALUES ('newEventsSince', ?)",
        arguments: [Date()])
    }
    migrator.registerMigration("v7: stats fixes") { db in
      // v6 backfilled captures only for tasks not soft-deleted; merged inbox duplicates are, and
      // were still captured.
      try db.execute(
        sql: """
          INSERT INTO history (id, taskId, projectId, kind, at, minutes, detail, areaId)
          SELECT randomblob(16), id, projectId, 'captured', createdAt, 0, 'backfilled', areaId
          FROM task t WHERE deletedAt IS NOT NULL
            AND NOT EXISTS (SELECT 1 FROM history h WHERE h.taskId = t.id AND h.kind = 'captured')
          """)
    }
    migrator.registerMigration("v8: estimate feedback") { db in
      try db.alter(table: "history") { t in
        t.add(column: "estimateLikely", .integer)
        t.add(column: "estimateWidth", .integer)
        t.add(column: "feedback", .text)
      }
      // Legacy minutes conflated missing estimates with zero. Only positive values are known.
      try db.execute(
        sql: "UPDATE history SET estimateLikely = minutes WHERE kind = 'done' AND minutes > 0")
      // Answers exist only from here on; earlier periods have no data for them.
      try db.execute(
        sql: "INSERT OR REPLACE INTO statMeta (key, value) VALUES ('estimatesSince', ?)",
        arguments: [Date()])
      try db.execute(
        sql: """
          CREATE TRIGGER statDirty_feedback AFTER UPDATE OF feedback ON history
          BEGIN INSERT INTO statDirty (at) VALUES (NEW.at); END;
          """)
    }
    migrator.registerMigration("v9: unknown estimates by row") { db in
      // Reminders completions logged before v8 kept no snapshot, so 0 minutes there does not say
      // whether the task had an estimate. Marked by row: a completion logged after v8 keeps its
      // snapshot even when Reminders dates it earlier. A database that already ran v8 cannot tell
      // its unestimated Reminders completions since then from older ones; v8 never shipped.
      try db.alter(table: "history") { t in t.add(column: "estimateUnknown", .boolean) }
      try db.execute(
        sql: """
          UPDATE history SET estimateUnknown = 1
          WHERE kind = 'done' AND minutes = 0 AND detail = 'completed in Reminders'
            AND estimateLikely IS NULL
          """)
    }
    migrator.registerMigration("v10: calendar outcomes") { db in
      try db.alter(table: "history") { $0.add(column: "appointmentOnDay", .boolean) }
      try db.execute(
        sql: """
          CREATE TABLE statOccurrence (
            day TEXT NOT NULL, seriesID TEXT NOT NULL, occurrenceDate DATETIME NOT NULL,
            timeOff BOOLEAN NOT NULL, PRIMARY KEY (day, seriesID, occurrenceDate)
          );
          CREATE INDEX statOccurrenceKey ON statOccurrence(seriesID, occurrenceDate);
          """)
      // A moved occurrence or a multi-day absence can affect days beyond the original date.
      for verb in ["INSERT", "UPDATE", "DELETE"] {
        let row = verb == "DELETE" ? "OLD" : "NEW"
        try db.execute(
          sql: """
            CREATE TRIGGER statOccurrence_\(verb) AFTER \(verb) ON occurrenceMark BEGIN
              INSERT INTO statDirty (day) SELECT day FROM statOccurrence
              WHERE seriesID = \(row).seriesID AND occurrenceDate = \(row).occurrenceDate;
            END
            """)
      }
    }
    migrator.registerMigration("v11: task timing", migrate: taskTiming)
    migrator.registerMigration("v12: pick actions") { db in
      try db.alter(table: "history") { t in
        t.add(column: "actionSource", .text)
        t.add(column: "displacedTaskId", .blob)
      }
      try db.execute(
        sql: "INSERT INTO statMeta (key, value) VALUES ('pickActionsSince', ?)", arguments: [Date()]
      )
    }
    migrator.registerMigration("v13: achievement evidence") { db in
      try db.alter(table: "history") { t in
        // A sync time stood in for a completion time Reminders didn't give.
        t.add(column: "timeUnknown", .boolean)
        // The completed occurrence: a routine's due date, "" without one.
        t.add(column: "occurrence", .text)
        // A recovery's cause: the work row that brought the project out of starvation.
        t.add(column: "causeId", .blob)
      }
      // Older Reminders completions kept no record of whether the sync time stood in.
      try db.execute(
        sql: """
          UPDATE history SET timeUnknown = 1
          WHERE kind = 'done' AND detail = 'completed in Reminders'
          """)
      // The permanent ledger: a row is never deleted, and its date only ever moves earlier.
      try db.create(table: "achievementAward") { t in
        t.column("badgeId", .text).notNull()
        t.column("tier", .integer).notNull()
        t.column("threshold", .integer).notNull()
        t.column("earnedAt", .datetime).notNull()
        t.column("utcOffset", .integer)
        // The crossing event, such as history:<uuid>, and the rule that awarded it.
        t.column("evidence", .text).notNull()
        t.column("rule", .text).notNull()
        t.column("discoveredAt", .datetime).notNull()
        // Earned before achievements were on, so found by replay rather than as it happened.
        t.column("backfill", .boolean).notNull()
        // Spoken, or silenced by turning achievements off.
        t.column("announced", .boolean).notNull().defaults(to: false)
        t.primaryKey(["badgeId", "tier"])
      }
      // Inbox clearances, project and goal transitions, recovery causes and occurrences exist
      // only from here on.
      try db.execute(
        sql: "INSERT OR REPLACE INTO statMeta (key, value) VALUES ('evidenceSince', ?)",
        arguments: [Date()])
    }
    return migrator
  }

  private static func timestamps(_ t: TableDefinition) {
    t.column("createdAt", .datetime).notNull()
    t.column("updatedAt", .datetime).notNull()
    t.column("deletedAt", .datetime)
  }
}
