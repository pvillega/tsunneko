import Foundation
import GRDB
import TaskPriorityCore
import Testing

@testable import TaskPriorityStore

/// Upgrades from every earlier schema version, on a database file with real rows, to the latest.
@Suite(.serialized) struct MigrationTests {
  /// Every migration that has shipped, in order. A new migration is appended here; a shipped one
  /// is never renamed, reordered or removed, or databases that ran it would run it again.
  static let shipped = [
    "v1", "v2: possible duplicates", "v3: reminder due dates", "v4: app lists", "v5: goals",
    "v6: stats", "v7: stats fixes", "v8: estimate feedback", "v9: unknown estimates by row",
    "v10: calendar outcomes",
    "v11: task timing",
    "v12: pick actions",
    "v13: achievement evidence",
  ]

  let area = UUID()
  let project = UUID()
  let done = UUID()
  let merged = UUID()
  let mission = UUID()
  let goal = UUID()
  let created = ISO8601DateFormatter().date(from: "2026-11-02T09:00:00Z")!
  let finished = ISO8601DateFormatter().date(from: "2026-11-03T10:00:00Z")!
  let historyIDs = [UUID(), UUID(), UUID()]

  func path() -> String {
    FileManager.default.temporaryDirectory
      .appendingPathComponent("tp-migration-\(UUID().uuidString).sqlite").path
  }

  /// Rows written with plain SQL, using only the columns the schema at that version has.
  func seed(_ db: Database) throws {
    try db.execute(
      sql: """
        INSERT INTO area (id, name, kind, weeklyHours, reminderListID, createdAt, updatedAt)
        VALUES (?, 'Work', 'work', 40, 'L-area', ?, ?)
        """, arguments: [area, created, created])
    try db.execute(
      sql: """
        INSERT INTO project (id, name, areaId, share, status, windows, createdAt, updatedAt)
        VALUES (?, 'Alpha', ?, 0.5, 'active', '[]', ?, ?)
        """, arguments: [project, area, created, created])
    try db.execute(
      sql: """
        INSERT INTO task (id, reminderID, title, notes, areaId, projectId, status, timedKind,
          estimateMin, estimateLikely, estimateMax, createdAt, updatedAt)
        VALUES (?, 'R1', 'Write report', 'Some notes', ?, ?, 'done', 'cue', 15, 30, 60, ?, ?)
        """, arguments: [done, area, project, created, created])
    try db.execute(
      sql: """
        INSERT INTO task (id, title, status, timedKind, createdAt, updatedAt, deletedAt)
        VALUES (?, 'Duplicate', 'inbox', 'cue', ?, ?, ?)
        """, arguments: [merged, created, created, finished])
    let history: [(UUID?, String, Int, String?)] = [
      (done, "done", 30, nil), (merged, "done", 0, "completed in Reminders"),
      (done, "snoozed", 0, "2026-11-04T09:00:00Z"),
    ]
    for (index, (task, kind, minutes, detail)) in history.enumerated() {
      try db.execute(
        sql: """
          INSERT INTO history (id, taskId, projectId, kind, at, minutes, detail)
          VALUES (?, ?, ?, ?, ?, ?, ?)
          """,
        arguments: [
          historyIDs[index], task, task == done ? project : nil, kind, finished, minutes, detail,
        ])
    }
    try db.execute(
      sql: """
        INSERT INTO occurrenceMark (seriesID, occurrenceDate, mark, updatedAt)
        VALUES ('S1', ?, 'done', ?)
        """, arguments: [finished, finished])
    try db.execute(
      sql: """
        INSERT INTO eventClassification (seriesID, classification, title, updatedAt)
        VALUES ('S2', 'timeOff', 'Holidays', ?)
        """, arguments: [created])
    try db.execute(
      sql: "INSERT INTO holiday (day, isHalf, updatedAt) VALUES (?, 1, ?)",
      arguments: [created, created])
    try db.execute(
      sql: """
        INSERT INTO ritualLog (id, kind, trigger, outcome, at)
        VALUES (?, 'dailyPlanning', ?, 'done', ?)
        """, arguments: [UUID(), created, finished])
    if try db.tableExists("statOccurrence") {
      try db.execute(
        sql: "INSERT INTO statOccurrence VALUES ('2026-11-03', 'S1', ?, 0)",
        arguments: [finished])
    }
    if try db.tableExists("mission") {
      try db.execute(
        sql: "INSERT INTO mission (id, name, areaId, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?)",
        arguments: [mission, "Ship v1", area, created, created])
    }
    if try db.tableExists("appList") {
      try db.execute(
        sql:
          "INSERT INTO appList (listID, kind, ownerId, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?)",
        arguments: ["L-app", "project", project, created, created])
    }
    if try db.tableExists("goal") {
      try db.execute(
        sql: """
          INSERT INTO goal (id, name, areaId, horizon, status, createdAt, updatedAt)
          VALUES (?, 'Run a 10k', ?, 'thisYear', 'active', ?, ?)
          """, arguments: [goal, area, created, created])
      try db.execute(
        sql: "INSERT INTO goalCheckIn (id, goalId, rating, at) VALUES (?, ?, 'slow', ?)",
        arguments: [UUID(), goal, finished])
    }
  }

  /// A database file at `version` with the seed rows, closed again as the app would leave it.
  func database(at version: String) throws -> String {
    let path = path()
    let queue = try DatabaseQueue(path: path)
    try Schema.migrator.migrate(queue, upTo: version)
    try queue.write { try seed($0) }
    try queue.close()
    return path
  }

  @Test func shippedMigrationsKeepTheirNamesAndOrder() {
    let all = Schema.migrator.migrations
    #expect(Array(all.prefix(Self.shipped.count)) == Self.shipped)
    #expect(Set(all).count == all.count)
  }

  @Test(arguments: shipped)
  func upgradingFromEachVersionKeepsTheDataAndReachesTheLatestSchema(_ version: String) throws {
    let start = Self.shipped.firstIndex(of: version)!
    func ran(_ step: String) -> Bool { Self.shipped.firstIndex(of: step)! > start }
    let path = try database(at: version)
    defer { try? FileManager.default.removeItem(atPath: path) }
    let store = try Store(path: path)

    try store.writer.read { db in
      // Every step ran once, in order, and nothing is left broken.
      #expect(try Schema.migrator.appliedMigrations(db) == Schema.migrator.migrations)
      #expect(
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM grdb_migrations") == Self.shipped.count)
      #expect(try String.fetchOne(db, sql: "PRAGMA integrity_check") == "ok")
      #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
      // Every row decodes into the type the code reads it with.
      #expect(try AreaRecord.fetchAll(db).map(\.name) == ["Work"])
      #expect(try ProjectRecord.fetchAll(db).map(\.name) == ["Alpha"])
      #expect(try TaskRecord.fetchCount(db) == 2)
      // The task inserts in seed fire the initial-stage trigger only on the new schema.
      let stages = try String.fetchAll(db, sql: "SELECT status FROM taskStage ORDER BY rowid")
      #expect(stages == (ran("v11: task timing") ? [] : ["done", "inbox"]))
      #expect(try OccurrenceMarkRecord.fetchCount(db) == 1)
      #expect(
        try Int.fetchOne(
          db,
          sql: "SELECT COUNT(*) FROM statOccurrence WHERE seriesID = 'S1' AND occurrenceDate = ?",
          arguments: [finished]) == (ran("v10: calendar outcomes") ? 0 : 1))
      #expect(try EventClassificationRecord.fetchOne(db)?.classification == .timeOff)
      #expect(try HolidayRecord.fetchOne(db)?.isHalf == true)
      #expect(try RitualLogRecord.fetchOne(db)?.kind == .dailyPlanning)
      #expect(try AppListRecord.fetchCount(db) == (ran("v4: app lists") ? 0 : 1))
      #expect(try GoalCheckInRecord.fetchCount(db) == (ran("v5: goals") ? 0 : 1))
      // Goals replaced missions: a mission becomes a goal; nothing is lost.
      let goals = try GoalRecord.fetchAll(db).map(\.name)
      #expect(goals == (ran("v5: goals") ? ["Ship v1"] : ["Run a 10k"]))
      #expect(try !db.tableExists("mission"))

      let task = try #require(try TaskRecord.fetchOne(db, key: done))
      #expect(task.title == "Write report" && task.notes == "Some notes")
      #expect(task.reminderID == "R1" && task.status == .done && task.projectId == project)
      #expect(task.estimateMin == 15 && task.estimateLikely == 30 && task.estimateMax == 60)
      let deleted = try #require(try TaskRecord.fetchOne(db, key: merged))
      #expect(deleted.deletedAt == finished)

      // Rows that were there keep their values; migrations only add what they describe.
      let rows = try HistoryRecord.fetchAll(db, keys: historyIDs)
      #expect(rows.count == 3)
      for row in rows {
        #expect(row.at == finished)
      }
      let app = try #require(rows.first { $0.id == historyIDs[0] })
      #expect(app.actionSource == nil && app.displacedTaskId == nil)
      #expect(app.kind == .done && app.minutes == 30 && app.taskId == done)
      #expect(app.projectId == project)
      #expect(app.estimateLikely == (ran("v8: estimate feedback") ? 30 : nil))
      let reminders = try #require(rows.first { $0.id == historyIDs[1] })
      #expect(reminders.detail == "completed in Reminders" && reminders.minutes == 0)
      let unknown = try Bool.fetchOne(
        db, sql: "SELECT estimateUnknown FROM history WHERE id = ?", arguments: [historyIDs[1]])
      #expect(unknown == (ran("v9: unknown estimates by row") ? true : nil))
      // A Reminders completion from before v13 may carry a sync time; an app Done doesn't.
      let timeUnknown = try Row.fetchAll(
        db, sql: "SELECT id, timeUnknown FROM history WHERE kind = 'done'"
      ).reduce(into: [UUID: Bool?]()) { $0[$1["id"]] = $1["timeUnknown"] as Bool? }
      let v13 = ran("v13: achievement evidence")
      #expect(timeUnknown[historyIDs[1]] == .some(v13 ? true : nil))
      #expect(timeUnknown[historyIDs[0]] == .some(nil))
      #expect(try db.tableExists("achievementAward"))
      #expect(
        try Date.fetchOne(db, sql: "SELECT value FROM statMeta WHERE key = 'evidenceSince'")
          != nil)
      #expect(rows.first { $0.id == historyIDs[2] }?.detail == "2026-11-04T09:00:00Z")
      // v6 adds a capture for each live task, v7 for deleted ones; never one twice.
      let captures = try HistoryRecord.filter(Column("kind") == "captured").fetchAll(db)
      let expected: [UUID] =
        (ran("v6: stats") ? [done] : []) + (ran("v7: stats fixes") ? [merged] : [])
      #expect(Set(captures.compactMap(\.taskId)) == Set(expected))
      #expect(captures.count == expected.count)
    }

    // The upgraded database works with the code: writes, reads and stats.
    let now = ISO8601DateFormatter().date(from: "2026-11-05T12:00:00Z")!
    try store.save(TaskRecord(inbox: "After upgrade", at: now), at: now)
    #expect(try store.tasks().contains { $0.title == "After upgrade" })
    let config = StatsConfig(
      calendar: StatsCalendar(firstWeekday: 2, yearStart: .newYear),
      timeZone: TimeZone(identifier: "UTC")!)
    let report = try store.statsReport(.week, config: config, now: now)
    #expect(report.value("tasks.done") == 2)

    // Achievements backfill from the upgraded rows with their own dates: the goal's creation
    // earns North Star; the ritual has no recorded offset, so its local day proves nothing; the
    // Reminders completion's time is unknown, so only the app's Done counts.
    let awards = try store.evaluateAchievements(calendar: config.calendar, now: now)
    #expect(awards.map(\.badgeID) == ["north-star"])
    #expect(awards.first?.earnedAt == created && awards.first?.backfill == true)
    let statuses = try store.achievementStatuses(calendar: config.calendar)
    #expect(
      statuses.first { $0.badge.id == "getting-things-done" }?.count
        == (ran("v13: achievement evidence") ? 1 : 2))
    #expect(statuses.first { $0.badge.id == "full-house" }?.count == 0)

    // Opening it again runs nothing and changes nothing.
    let before = try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM history") }
    let again = try Store(path: path)
    try again.writer.read { (db: Database) throws in
      #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM history") == before)
      #expect(
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM grdb_migrations") == Self.shipped.count)
    }
  }

  @Test func aFailedMigrationRollsBackAndTheNextLaunchFinishes() throws {
    let path = try database(at: "v5: goals")
    defer { try? FileManager.default.removeItem(atPath: path) }
    // The real steps, then one that changes schema and data before it fails.
    var failing = Schema.migrator
    struct Failure: Error {}
    failing.registerMigration("test: fails halfway") { db in
      try db.alter(table: "task") { t in t.add(column: "halfDone", .text) }
      try db.execute(sql: "UPDATE task SET title = 'changed'")
      throw Failure()
    }
    let queue = try DatabaseQueue(path: path)
    #expect(throws: Failure.self) { try failing.migrate(queue) }
    try queue.read { (db: Database) throws in
      // The failed step left no trace; the steps before it are complete and recorded.
      #expect(try Schema.migrator.appliedMigrations(db) == Self.shipped)
      #expect(try !db.columns(in: "task").contains { $0.name == "halfDone" })
      #expect(
        try String.fetchAll(db, sql: "SELECT title FROM task ORDER BY title") == [
          "Duplicate", "Write report",
        ])
      #expect(try String.fetchOne(db, sql: "PRAGMA integrity_check") == "ok")
    }
    try queue.close()

    // A step that breaks a reference is rolled back too, not committed with a dangling row.
    var dangling = Schema.migrator
    dangling.registerMigration("test: breaks a reference") { db in
      try db.execute(sql: "UPDATE task SET areaId = ? WHERE id = ?", arguments: [UUID(), done])
    }
    let second = try DatabaseQueue(path: path)
    #expect(throws: (any Error).self) { try dangling.migrate(second) }
    #expect(try second.read { try TaskRecord.fetchOne($0, key: done)?.areaId } == area)
    try second.close()

    // The next launch, without the broken step, opens it normally.
    let store = try Store(path: path)
    #expect(try store.task(id: done)?.title == "Write report")
  }

  @Test func aDatabaseFromANewerBuildIsNotOpened() throws {
    let path = try database(at: Self.shipped.last!)
    defer { try? FileManager.default.removeItem(atPath: path) }
    let queue = try DatabaseQueue(path: path)
    try queue.write { db in
      try db.execute(
        sql: "INSERT INTO grdb_migrations (identifier) VALUES ('v99: from the future')")
    }
    try queue.close()
    #expect(throws: StoreError.newerDatabase) { try Store(path: path) }
  }
}
