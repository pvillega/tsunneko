import Foundation

/// Keep occurrence keys, never titles, so a mark added or removed later still applies.
public struct CalendarLoad: Sendable {
  public let commitments: Set<OccurrenceKey>
  public let minutes: Int
  public let travelMinutes: Int
  public let timeOff: Set<OccurrenceKey>
}

extension EngineContext {
  /// Count an overnight commitment and its travel once, on the start day. Only the
  /// commitment's duration splits across days. Marks affect outcomes, not scheduled load.
  public func calendarLoad(_ events: [CalendarEvent], on day: LocalDay) -> CalendarLoad {
    var context = self
    context.marks = [:]
    let start = day.start(in: calendar)
    let end = day.adding(days: 1).start(in: calendar)
    var commitments = Set<OccurrenceKey>()
    var timeOff = Set<OccurrenceKey>()
    var minutes = 0
    var travel = 0
    for event in events where event.start < end && event.end > start {
      if context.isDayOff(event) { timeOff.insert(event.key) }
      guard context.isCommitment(event) else { continue }
      if event.start >= start, commitments.insert(event.key).inserted {
        travel += event.travelMinutes ?? 0
      }
      minutes += Int(min(event.end, end).timeIntervalSince(max(event.start, start)) / 60)
    }
    return CalendarLoad(
      commitments: commitments, minutes: minutes, travelMinutes: travel,
      timeOff: timeOff)
  }
}
