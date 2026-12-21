import Foundation
import TaskPriorityCore
import Testing

@testable import TaskPriorityStore

@Suite struct StatsDaylightSavingTests {
  @Test(arguments: [23, 25])
  func localMidnightsBoundDailyAndWeeklyCounts(hours: Int) throws {
    let store = try Store.inMemory()
    let config = StatsConfig(
      calendar: StatsCalendar(firstWeekday: 2, yearStart: .newYear),
      timeZone: TimeZone(identifier: "Europe/Madrid")!)
    let sunday = LocalDay(iso: hours == 23 ? "2026-03-29" : "2026-10-25")!
    let monday = sunday.adding(days: 1)
    let start = config.start(of: sunday)
    let end = config.start(of: monday)
    #expect(end.timeIntervalSince(start) == Double(hours * 3600))

    // Madrid switches at 01:00 UTC. In October both instants read 02:30 locally.
    let before = ISO8601DateFormatter().date(from: "\(sunday.iso)T00:30:00Z")!
    let after = before.addingTimeInterval(3600)
    for at in [start.addingTimeInterval(-1), start, before, after, end.addingTimeInterval(-1), end]
    {
      var event = HistoryRecord(taskId: nil, projectId: nil, kind: .done, at: at)
      // Legacy events use the configured zone's offset at each instant.
      event.utcOffset = nil
      try store.record(event)
    }

    let day = try store.statsReport(.day, offset: -1, config: config, now: end)
    #expect(day.period.range == sunday...sunday)
    #expect(day.value("tasks.done") == 4)
    #expect(day.previousValue("tasks.done") == 1)
    let today = try store.statsReport(.day, config: config, now: end)
    #expect(today.period.range == monday...monday)
    #expect(today.value("tasks.done") == 1)
    let week = try store.statsReport(.week, offset: -1, config: config, now: end)
    #expect(week.period.range == sunday.adding(days: -6)...sunday)
    #expect(week.value("tasks.done") == 5)
  }
}
