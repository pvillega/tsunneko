import Foundation
import Testing

@testable import TaskPriorityCore

@Suite struct CalendarSetupTests {
  @Test func onlyTheEntryNameSuggestsAClassNeverItsCalendar() {
    let cases: [(String, EventClassification?)] = [
      ("Summer vacation", .timeOff),
      ("Día festivo local", .timeOff),
      ("Out of office", .timeOff),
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
