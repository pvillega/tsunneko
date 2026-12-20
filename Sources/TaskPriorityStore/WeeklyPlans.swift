import Foundation
import GRDB
import TaskPriorityCore

extension Store {
  static func snapshotWeeklyPlan(_ db: Database, at now: Date) throws {
    // Match the review's next actions, including those beyond the twelve-row preview.
    let order = try UUID.fetchAll(
      db,
      sql: """
        SELECT id FROM task WHERE status = 'next' AND deletedAt IS NULL AND orphanedAt IS NULL
        ORDER BY planRank IS NULL, planRank, createdAt, title, id
        """)
    let detail = String(decoding: try JSONEncoder().encode(order), as: UTF8.self)
    try HistoryRecord(taskId: nil, projectId: nil, kind: .weeklyPlan, at: now, detail: detail)
      .insert(db)
  }

  /// A fresh review replaces the plan for the upcoming week, even if it cleared the list.
  static func weeklyPlans(_ db: Database, _ config: StatsConfig, range: ClosedRange<LocalDay>)
    throws
    -> [LocalDay: Set<UUID>]
  {
    var plans: [LocalDay: Set<UUID>] = [:]
    for row in try Row.fetchAll(
      db,
      sql: """
        SELECT at, utcOffset, detail FROM history WHERE kind = 'weeklyPlan' ORDER BY at, rowid
        """)
    {
      let day = config.day(row["at"], offset: row["utcOffset"])
      let start = config.calendar.period(.week, containing: day).end.adding(days: 1)
      guard start <= range.upperBound, start.adding(days: 6) >= range.lowerBound else { continue }
      let detail: String = row["detail"]
      plans[start] = try JSONDecoder().decode(Set<UUID>.self, from: Data(detail.utf8))
    }
    return plans
  }
}
