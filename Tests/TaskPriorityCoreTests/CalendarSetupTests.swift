import Foundation
import Testing

@testable import TaskPriorityCore

@Suite struct CalendarSetupTests {
  @Test func onlyTheEntryNameSuggestsAClassNeverItsCalendar() {
    let cases: [(String, EventClassification?)] = [
      ("Summer vacation", .timeOff),
      ("Día festivo local", .timeOff),
      ("Out of office", .timeOff),
      ("Team time off", .timeOff),
      ("Day off", .timeOff),
      ("Two days off", .timeOff),
      ("Ana & Luis's Anniversary", .anniversary),
      ("Cumpleaños de Ana", .birthday),
      ("Mum's b-day", .birthday),
      // Names that say nothing: no default, even inside a "Holidays" or "Birthdays" calendar.
      ("Christmas Day", nil),
      ("Groundhog Day", nil),
      ("Ana García", nil),
      // Whole words only.
      ("Holidaymakers meetup", nil),
    ]
    for (name, expected) in cases {
      #expect(EventClassification.suggested(name: name) == expected, "\(name)")
    }
  }

  @Test func seriesListAllDayFirstByTitleAndShowTheNextOccurrence() {
    func timed(_ title: String, day: Int, hour: Int) -> CalendarEvent {
      CalendarEvent(
        key: OccurrenceKey(externalIdentifier: title, occurrenceDate: Week.at(day, hour)),
        title: title, calendarID: "work", start: Week.at(day, hour),
        end: Week.at(day, hour + 1), isRecurring: true)
    }
    let holiday = CalendarEvent(
      key: OccurrenceKey(externalIdentifier: "Vacation", occurrenceDate: Week.at(4, 0)),
      title: "Vacation", calendarID: "work", start: Week.at(4, 0), end: Week.at(5, 0),
      isAllDay: true)
    let events = [
      timed("Standup", day: 0, hour: 9), timed("Standup", day: 1, hour: 9),
      timed("Standup", day: 2, hour: 9), timed("Retro", day: 3, hour: 15), holiday,
    ]
    // Tuesday's standup ends exactly now, so it is over and Wednesday's is next.
    let series = CalendarSeries.group(events, now: Week.at(1, 10), calendar: Week.calendar)
    #expect(series.map(\.title) == ["Vacation", "Retro", "Standup"])
    #expect(series.last?.next == Week.at(2, 9))
    #expect(series.last?.occurrences == 3)
  }

  /// Santiago's clocks go forward at midnight on 6 Sep 2026, yet each later day is still its
  /// midnight, so a holiday on 7 Sep matches the trip's day.
  @Test func allDayDaysStayMidnightsAcrossAMidnightClockChange() {
    let santiago = calendar(in: "America/Santiago")
    let trip = CalendarEvent(
      key: OccurrenceKey(
        externalIdentifier: "trip", occurrenceDate: clock(santiago, 2026, 9, 5, 0)),
      title: "Trip", calendarID: "a",
      start: santiago.startOfDay(for: clock(santiago, 2026, 9, 5, 12)),
      end: santiago.startOfDay(for: clock(santiago, 2026, 9, 8, 12)), isAllDay: true)
    let days =
      CalendarSeries.group([trip], now: clock(santiago, 2026, 9, 1, 12), calendar: santiago)
      .first?.days ?? []
    #expect(
      days == Set((5...7).map { santiago.startOfDay(for: clock(santiago, 2026, 9, $0, 12)) }))
  }

  /// An all-day invite spanning centuries counts only the days inside the window read.
  @Test func allDayDaysStayInsideTheWindow() {
    let utc = calendar(in: "UTC")
    let away = CalendarEvent(
      key: OccurrenceKey(externalIdentifier: "away", occurrenceDate: clock(utc, 1000, 1, 1, 0)),
      title: "Away", calendarID: "a", start: clock(utc, 1000, 1, 1, 0),
      end: clock(utc, 2027, 1, 1, 0), isAllDay: true)
    let window = DateInterval(start: clock(utc, 2026, 12, 1, 0), end: clock(utc, 2026, 12, 4, 0))
    let days =
      CalendarSeries.group([away], now: window.start, calendar: utc, window: window).first?.days
      ?? []
    #expect(days == Set((1...3).map { clock(utc, 2026, 12, $0, 0) }))
  }

  @Test func onlyAllDaySeriesAreSameDayCandidates() {
    let day = Week.at(2, 0)
    func series(_ id: String, _ calendarID: String, allDay: Bool) -> CalendarSeries {
      CalendarSeries(
        id: id, title: id, calendarID: calendarID, isAllDay: allDay, occurrences: 1, next: day,
        days: [day])
    }
    let holiday = series("Holiday", "work", allDay: true)
    let festivo = series("Festivo", "spain", allDay: true)
    let standup = series("Standup", "spain", allDay: false)
    let all = [holiday, festivo, standup]
    #expect(holiday.sameDayCandidates(in: all).map(\.id) == ["Festivo"])
    #expect(standup.sameDayCandidates(in: all).isEmpty)
  }

  @Test func sameDayCandidatesAreAllDaySeriesInOtherCalendarsSharingADay() {
    let calendar = Week.calendar
    func allDay(_ title: String, _ cal: String, day: Int, days: Int = 1) -> CalendarEvent {
      CalendarEvent(
        key: OccurrenceKey(externalIdentifier: "\(title)-\(cal)", occurrenceDate: Week.at(day, 0)),
        title: title, calendarID: cal, start: Week.at(day, 0), end: Week.at(day + days, 0),
        isAllDay: true)
    }
    let events = [
      allDay("Christmas Day", "work", day: 2),
      allDay("Navidad", "spain", day: 2),
      allDay("Ana's birthday", "birthdays", day: 2),
      // Covers days 1 to 3, so it shares day 2.
      allDay("Ski trip", "family", day: 1, days: 3),
      allDay("Boxing Day", "spain", day: 3),
      allDay("Office closed", "work", day: 2),
      CalendarEvent(
        key: OccurrenceKey(externalIdentifier: "standup", occurrenceDate: Week.at(2, 9)),
        title: "Standup", calendarID: "spain", start: Week.at(2, 9), end: Week.at(2, 10),
        isRecurring: true),
    ]
    let series = CalendarSeries.group(events, now: Week.at(0, 0), calendar: calendar)
    let christmas = series.first { $0.title == "Christmas Day" }!
    #expect(
      Set(christmas.sameDayCandidates(in: series).map(\.title))
        == ["Navidad", "Ana's birthday", "Ski trip"])
    #expect(series.first { $0.title == "Ski trip" }!.days.count == 3)
    #expect(series.first { $0.title == "Standup" }!.sameDayCandidates(in: series).isEmpty)
  }
}
