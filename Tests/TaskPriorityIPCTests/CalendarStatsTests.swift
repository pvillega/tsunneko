import Foundation
import TaskPriorityCore
import TaskPriorityStore
import Testing

@testable import TaskPriorityIPC

@Suite struct CalendarStatsTests {
  @Test func calendarOutcomesReachReportsCSVAndMCP() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.firstWeekday = 2
    calendar.timeZone = .current
    let day = LocalDay(iso: "2040-06-12")!
    let start = day.start(in: calendar)
    let tomorrow = day.adding(days: 1).start(in: calendar)
    let now = day.adding(days: 2).start(in: calendar)
    let context = EngineContext(now: now, calendar: calendar)
    let config = StatsConfig(
      calendar: StatsCalendar(firstWeekday: 2, yearStart: .newYear), timeZone: .current)
    let store = try Store.inMemory()
    let service = TaskService(store: store, reminders: FakeReminders())
    var appointment = TaskRecord(inbox: "Private", at: start)
    appointment.timedKind = .appointment
    appointment.time = start.addingTimeInterval(3600)
    try store.save(appointment, at: start)
    try service.complete(appointment.id, now: tomorrow.addingTimeInterval(-1))
    var late = TaskRecord(inbox: "Late", at: start)
    late.timedKind = .appointment
    late.time = tomorrow.addingTimeInterval(-1)
    try store.save(late, at: start)
    try service.complete(late.id, now: tomorrow)
    // A cue done on its day is not an appointment kept.
    var cue = TaskRecord(inbox: "Call back", at: start)
    cue.timedKind = .cue
    cue.time = start.addingTimeInterval(7200)
    try store.save(cue, at: start)
    try service.complete(cue.id, now: start.addingTimeInterval(7300))

    let away = CalendarEvent(
      key: OccurrenceKey(externalIdentifier: "leave", occurrenceDate: start),
      title: "Private", calendarID: "work", start: start, end: now, isAllDay: true)
    let meeting = CalendarEvent(
      key: OccurrenceKey(externalIdentifier: "meeting", occurrenceDate: start),
      title: "Private", calendarID: "work", start: tomorrow.addingTimeInterval(-900),
      end: tomorrow.addingTimeInterval(1800), travelMinutes: 23)
    var free = meeting
    free.availability = .free
    free.travelMinutes = 40
    free.key.seriesID = "free"
    try store.setHoliday(Holiday(day: start, isHalf: true), calendar: calendar, at: now)
    try store.setHoliday(Holiday(day: tomorrow), calendar: calendar, at: now)
    let today = EngineContext(
      now: tomorrow.addingTimeInterval(-1), calendar: calendar, events: [away])
    try store.recordStatsTick(context: today, rituals: [], inboxCount: 0, config: config)
    let provisional = try store.statsReport(.month, config: config, now: today.now)
    #expect(provisional.value("calendar.daysOff") == 1)
    #expect(provisional.value("calendar.unmarked") == nil)
    for date in [day, day.adding(days: 1)] {
      let load = context.calendarLoad([away, meeting, free], on: date)
      try store.recordCalendarDay(date, load: load, at: now)
    }
    func report() throws -> StatsReport { try store.statsReport(.month, config: config, now: now) }
    let stats = try report()
    #expect(stats.value("calendar.commitments") == 1)
    #expect(stats.value("calendar.commitmentMinutes") == 45)
    #expect(stats.value("calendar.travelMinutes") == 23)
    #expect(stats.value("calendar.daysOff") == 2)
    #expect(stats.value("calendar.unmarked") == 1)
    #expect(stats.value("appointments.doneOnDay") == 1)
    let csv = try store.statsCSV(config: config, now: now)
    #expect(csv.contains("calendar.travelMinutes,all,,,23,minutes"))
    #expect(csv.contains("calendar.daysOff,all,,,2,days"))
    #expect(csv.contains("calendar.unmarked,all,,,1,count"))
    #expect(csv.contains("appointments.doneOnDay,all,,,1,count"))
    #expect(!csv.contains("Private"))
    let handler = IPCHandler(
      service: service, engineContext: { _ in context }, calendar: calendar, clock: { now })
    guard case .stats(let reply) = handler.handle(.stats(StatsRequest(period: .month))) else {
      Issue.record("stats failed")
      return
    }
    for id in [
      "calendar.travelMinutes", "calendar.daysOff", "calendar.unmarked", "appointments.doneOnDay",
    ] {
      #expect(reply.metrics.first { $0.id == id }?.value == stats.value(id))
    }
    try store.setMark(.done, for: meeting.key, at: now)
    #expect(try report().value("calendar.unmarked") == 0)
    try store.setMark(.skipped, for: away.key, at: now)
    #expect(try report().value("calendar.daysOff") == 1.5)
    try store.setMark(nil, for: meeting.key, at: now)
    #expect(try report().value("calendar.unmarked") == 1)
    try store.record(
      HistoryRecord(taskId: appointment.id, projectId: nil, kind: .reopened, at: now))
    #expect(try report().value("appointments.doneOnDay") == 0)
  }
}
