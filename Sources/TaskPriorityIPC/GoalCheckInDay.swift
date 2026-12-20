import Foundation
import TaskPriorityCore
import TaskPriorityStore

/// Like the CSV day rows, only nonzero counts. Keep names and notes out of stats.
public struct GoalCheckInDay: Codable, Sendable, Equatable {
  public let goalID: UUID
  public let day: String
  public let counts: [String: Int]

  static func totals(_ strip: GoalCheckInStrip) -> [Self] {
    let days = Dictionary(grouping: strip.marks, by: \.day)
    return days.sorted { $0.key < $1.key }.map { day, marks in
      let counts = Dictionary(grouping: marks) { "goals.checkIns.\($0.rating.rawValue)" }
      return Self(goalID: strip.id, day: day.iso, counts: counts.mapValues(\.count))
    }
  }
}
