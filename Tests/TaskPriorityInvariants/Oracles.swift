import Foundation
import PropertyBased
import TaskPriorityCore

// What the requirements say, written from the requirements document, not from the engine.
// Never call engine helpers here (this target has no `@testable import` for that reason): an
// oracle copied from the code agrees with the code whatever it does.

enum Requirement {
  /// Q7 and C23: timed events take over unless free, cancelled, declined, or marked done or
  /// skipped. Every calendar counts while none are chosen.
  static func takesOver(_ event: CalendarEvent, marks: [OccurrenceKey: OccurrenceMark]) -> Bool {
    !event.isAllDay && event.availability != .free && !event.isCancelled && !event.isDeclined
      && marks[event.key] == nil
  }

  /// The one countdown rule (confirmed 10 Dec 2026): leave-by is the start, or the start minus
  /// travel when the event has travel.
  static func leaveBy(_ event: CalendarEvent) -> Date {
    event.start.addingTimeInterval(-Double(event.travelMinutes ?? 0) * 60)
  }
}

/// Counts how often generated cases reach the states a rule exists for, and reports any state
/// that falls below its floor. A rule whose inputs never reach a takeover proves nothing about
/// takeovers. Floors sit well below the measured rates, so they fail only when a generator
/// changes, not by chance.
final class Reach: @unchecked Sendable {
  private let lock = NSLock()
  private var cases = 0
  private var counts: [String: Int] = [:]

  func record(_ states: Set<String>) {
    lock.lock()
    defer { lock.unlock() }
    cases += 1
    for state in states { counts[state, default: 0] += 1 }
  }

  /// The states below their floor, as messages; empty when every floor is met. Judged only when
  /// exactly `cases` ran: a failing run stops early and replays cases while shrinking, and its
  /// failure is the thing to report.
  func shortfalls(after cases: Int, _ floors: [String: Double]) -> [String] {
    lock.lock()
    defer { lock.unlock() }
    guard self.cases == cases else { return [] }
    return floors.sorted { $0.key < $1.key }.compactMap { state, floor in
      let share = cases == 0 ? 0 : Double(counts[state] ?? 0) / Double(cases)
      return share >= floor
        ? nil : "only \(counts[state] ?? 0) of \(cases) cases reached \"\(state)\" (floor \(floor))"
    }
  }
}

/// One of `values`, shrinking toward the first.
func oneOf<T: Sendable>(_ values: [T]) -> Generator<T, Shrink.Integer<Int>> {
  Gen.int(in: 0...(values.count - 1)).map { values[$0] }
}
