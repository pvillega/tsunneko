import Foundation
import GRDB
import TaskPriorityCore

/// The strip keeps the order within a day, which the daily totals cannot recover.
public struct GoalCheckInStrip: Identifiable, Sendable {
  public struct Mark: Sendable {
    public let day: LocalDay
    public let rating: GoalCheckIn.Rating
  }

  public let id: UUID
  public let name: String
  public fileprivate(set) var marks: [Mark]
}

extension Store {
  static func goalCheckInStrips(
    _ db: Database, _ config: StatsConfig, range: ClosedRange<LocalDay>
  ) throws -> [GoalCheckInStrip] {
    let rows = try Row.fetchCursor(
      db,
      sql: """
        SELECT g.id, g.name, c.at, c.utcOffset, c.rating
        FROM goalCheckIn c JOIN goal g ON g.id = c.goalId
        WHERE c.at >= ? AND c.at < ?
        ORDER BY g.name COLLATE NOCASE, g.id, c.at, c.rowid
        """,
      arguments: [
        config.start(of: range.lowerBound).addingTimeInterval(-36 * 3600),
        config.start(of: range.upperBound.adding(days: 1)).addingTimeInterval(36 * 3600),
      ])
    var strips: [GoalCheckInStrip] = []
    while let row = try rows.next() {
      let day = config.day(row["at"], offset: row["utcOffset"])
      guard range.contains(day), let rating = GoalCheckIn.Rating(rawValue: row["rating"]) else {
        continue
      }
      let id: UUID = row["id"]
      if strips.last?.id != id {
        strips.append(.init(id: id, name: row["name"], marks: []))
      }
      strips[strips.count - 1].marks.append(.init(day: day, rating: rating))
    }
    return strips
  }
}
