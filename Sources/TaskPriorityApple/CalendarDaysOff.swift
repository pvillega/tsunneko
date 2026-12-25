import Foundation
import TaskPriorityCore

/// Shared by the guide and off-main MCP calls. Keep only dates, not years of calendar events.
public final class CalendarDaysOff: @unchecked Sendable {
  private struct Key: Equatable {
    let start: Date
    let end: Date
    let calendar: Calendar
    let calendars: Set<String>?
    let classifications: [String: EventClassification]
    let skipped: Set<OccurrenceKey>
  }

  private let bridge: any RemindersBridge
  private var observer: NSObjectProtocol?
  private let lock = NSLock()
  private var generation = 0
  private var cached: (key: Key, days: [Holiday])?

  public init(bridge: any RemindersBridge) {
    self.bridge = bridge
    observer = bridge.observeChanges { [weak self] in self?.invalidate() }
  }

  deinit {
    if let observer { NotificationCenter.default.removeObserver(observer) }
  }

  private func invalidate() {
    lock.withLock {
      generation += 1
      cached = nil
    }
  }

  public func days(since start: Date, context: EngineContext) -> [Holiday] {
    guard bridge.hasCalendarAccess else {
      invalidate()
      return []
    }
    let calendar = context.calendar
    let end = calendar.dateInterval(of: .day, for: context.now)!.end
    let key = Key(
      start: start, end: end, calendar: calendar, calendars: context.commitmentCalendarIDs,
      classifications: context.classifications,
      skipped: Set(context.marks.compactMap { $0.value == .skipped ? $0.key : nil }))
    let (version, entry) = lock.withLock { (generation, cached) }
    if let entry, entry.key == key { return entry.days }

    // EventKit caps a predicate at four years. Split long histories and count an overlapping
    // holiday only once, even when it spans a query boundary.
    var days = Set<Date>()
    var lower = start
    while lower < end {
      let upper = min(end, calendar.date(byAdding: .year, value: 3, to: lower)!)
      for event in bridge.events(in: DateInterval(start: lower, end: upper))
      where context.isDayOff(event) && !key.skipped.contains(event.key) {
        // From the query's start, not the event's: an invite spanning centuries would otherwise
        // add every day back to its start, on the main thread, after each change.
        var day = calendar.startOfDay(for: max(event.start, lower))
        while day < event.end && day < end {
          days.insert(day)
          day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
      }
      lower = upper
    }
    let result = days.sorted().map { Holiday(day: $0) }
    // A notification during the read must not let an old result repopulate the cache.
    lock.withLock {
      if generation == version { cached = (key, result) }
    }
    return result
  }
}
