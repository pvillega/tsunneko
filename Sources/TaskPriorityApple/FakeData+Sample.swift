import Foundation
import TaskPriorityCore

extension FakeData {
  /// The data set a new fake store starts with, with dates around `now`: reminder lists for work,
  /// home, errands, someday and waiting, and work, personal, holiday and birthday calendars.
  /// Identifiers are fixed, so resetting to the sample keeps the app's tasks linked to them.
  public static func sample(now: Date = Date(), calendar: Calendar = .current) -> FakeData {
    let today = calendar.startOfDay(for: now)
    func day(_ offset: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
      calendar.date(
        bySettingHour: hour, minute: minute, second: 0,
        of: calendar.date(byAdding: .day, value: offset, to: today)!)!
    }
    func due(_ offset: Int, _ hour: Int? = nil, _ minute: Int = 0) -> [String: Int] {
      let date = day(offset, hour ?? 0, minute)
      let units: Set<Calendar.Component> =
        hour == nil ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute]
      return ComponentsCoding.dictionary(calendar.dateComponents(units, from: date))!
    }
    /// Midnight on `month`/`day` in `year`, for yearly all-day events.
    func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
      calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }
    /// The same month and day as `offset` days from now, in `year`.
    func birthday(_ offset: Int, born year: Int) -> Date {
      var parts = calendar.dateComponents([.month, .day], from: day(offset))
      parts.year = year
      return calendar.date(from: parts)!
    }
    func nextDay(_ date: Date) -> Date { calendar.date(byAdding: .day, value: 1, to: date)! }
    let weekStart = calendar.date(
      byAdding: .weekOfYear, value: -2,
      to: calendar.dateInterval(of: .weekOfYear, for: today)!.start)!
    // Weeks start on Sunday or Monday depending on the locale.
    let mondayTwoWeeksAgo = (0..<7).map { calendar.date(byAdding: .day, value: $0, to: weekStart)! }
      .first { calendar.component(.weekday, from: $0) == 2 }!
    func atTime(_ base: Date, _ hour: Int, _ minute: Int = 0) -> Date {
      calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base)!
    }
    let year = calendar.component(.year, from: today)

    typealias R = Reminder
    typealias E = Event
    return FakeData(
      lists: [
        .init(id: "list-work", title: "Work", source: "Fake"),
        .init(id: "list-home", title: "Home", source: "Fake"),
        .init(id: "list-errands", title: "Errands", source: "Fake"),
        .init(id: "list-someday", title: "Someday", source: "Fake"),
        .init(id: "list-waiting", title: "Waiting For", source: "Fake"),
        .init(id: "list-reminders", title: "Reminders", source: "Fake"),
        // Unused lists for the 15-day check: one with only completed reminders, one empty.
        .init(id: "list-lisbon", title: "Lisbon trip", source: "Fake"),
        .init(id: "list-old", title: "Old ideas", source: "Fake"),
      ],
      calendars: [
        .init(id: "cal-work", title: "Work", source: "Fake"),
        .init(id: "cal-personal", title: "Personal", source: "Fake"),
        .init(id: "cal-holidays", title: "Holidays in Spain", source: "Fake"),
        .init(id: "cal-birthdays", title: "Birthdays", source: "Fake"),
      ],
      reminders: [
        R(
          id: "rem-roadmap", listID: "list-work", title: "Draft the Q1 roadmap",
          notes: "Start from the planning notes in the shared drive.", due: due(3)),
        R(
          id: "rem-budget", listID: "list-work", title: "Reply to Ana about the budget",
          due: due(0, 16)),
        R(id: "rem-review", listID: "list-work", title: "Review Luis's pull request"),
        R(
          id: "rem-flights", listID: "list-work", title: "Book flights for the Berlin offsite",
          due: due(10)),
        R(
          id: "rem-invoice", listID: "list-work", title: "Send the November invoice",
          isCompleted: true, completionDate: day(-1, 17)),
        R(
          id: "rem-lisbon-hotel", listID: "list-lisbon", title: "Book the hotel in Lisbon",
          isCompleted: true, completionDate: day(-40, 10)),
        R(
          id: "rem-lisbon-tickets", listID: "list-lisbon", title: "Buy train tickets to Lisbon",
          isCompleted: true, completionDate: day(-38, 18)),
        R(id: "rem-tap", listID: "list-home", title: "Fix the bathroom tap"),
        R(id: "rem-plumber", listID: "list-home", title: "Call the plumber", due: due(1, 10)),
        R(
          id: "rem-electricity", listID: "list-home", title: "Pay the electricity bill",
          due: due(5)),
        R(
          id: "rem-plants", listID: "list-home", title: "Water the plants",
          due: ComponentsCoding.dictionary(
            calendar.dateComponents(
              [.year, .month, .day, .hour, .minute],
              from: firstOccurrence(weekdays: [1], minute: 9 * 60, after: now, calendar: calendar)
            )), recurrence: "FREQ=WEEKLY;BYDAY=SU"),
        R(id: "rem-ink", listID: "list-errands", title: "Buy printer ink"),
        R(
          id: "rem-dry-cleaning", listID: "list-errands", title: "Pick up the dry cleaning",
          due: due(2, 18, 30)),
        R(id: "rem-library", listID: "list-errands", title: "Return the library books"),
        R(id: "rem-italian", listID: "list-someday", title: "Learn Italian"),
        R(id: "rem-japan", listID: "list-someday", title: "Plan a trip to Japan"),
        R(id: "rem-bookshelf", listID: "list-someday", title: "Build a bookshelf"),
        R(
          id: "rem-electrician", listID: "list-waiting", title: "Quote from the electrician",
          due: due(4)),
        R(
          id: "rem-mum", listID: "list-reminders", title: "Call Mum", due: due(2, 19),
          recurrence: "FREQ=WEEKLY;INTERVAL=2"),
        R(id: "rem-passport", listID: "list-reminders", title: "Renew passport"),
      ],
      events: [
        E(
          id: "ev-standup", calendarID: "cal-work", title: "Team standup",
          start: atTime(mondayTwoWeeksAgo, 9, 30), end: atTime(mondayTwoWeeksAgo, 9, 45),
          recurrence: "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"),
        E(
          id: "ev-one-on-one", calendarID: "cal-work", title: "1:1 with Marta",
          start: atTime(calendar.date(byAdding: .day, value: 1, to: mondayTwoWeeksAgo)!, 11),
          end: atTime(calendar.date(byAdding: .day, value: 1, to: mondayTwoWeeksAgo)!, 11, 30),
          recurrence: "FREQ=WEEKLY"),
        E(
          id: "ev-planning", calendarID: "cal-work", title: "Quarterly planning",
          start: day(0, 15), end: day(0, 16, 30)),
        E(
          id: "ev-workshop", calendarID: "cal-work", title: "Client workshop at Acme",
          start: day(1, 10), end: day(1, 12), location: "Calle de Alcalá 45, Madrid",
          travelMinutes: 25),
        E(
          id: "ev-focus", calendarID: "cal-work", title: "Focus block", start: day(1, 14),
          end: day(1, 16), availability: .free),
        E(
          id: "ev-all-hands", calendarID: "cal-work", title: "Optional: all hands",
          start: day(2, 17), end: day(2, 18), isDeclined: true),
        E(
          id: "ev-vendor", calendarID: "cal-work", title: "Vendor call (tentative)",
          start: day(3, 12), end: day(3, 12, 30), availability: .tentative),
        E(
          id: "ev-dentist", calendarID: "cal-personal", title: "Dentist", start: day(2, 18),
          end: day(2, 18, 45), location: "Clínica Dental Sol, Calle Mayor 10, Madrid"),
        E(
          id: "ev-dinner", calendarID: "cal-personal", title: "Dinner with friends",
          start: day(4, 21), end: day(4, 23)),
        E(
          id: "ev-anniversary", calendarID: "cal-personal", title: "Wedding anniversary",
          start: birthday(12, born: 2015), end: nextDay(birthday(12, born: 2015)), isAllDay: true,
          availability: .free, recurrence: "FREQ=YEARLY"),
        E(
          id: "ev-bridge-day", calendarID: "cal-holidays", title: "Office closed (bridge day)",
          start: day(6), end: day(7), isAllDay: true),
        E(
          id: "ev-immaculate", calendarID: "cal-holidays", title: "Immaculate Conception",
          start: date(year - 5, 12, 8), end: date(year - 5, 12, 9), isAllDay: true,
          recurrence: "FREQ=YEARLY"),
        E(
          id: "ev-christmas", calendarID: "cal-holidays", title: "Christmas Day",
          start: date(year - 5, 12, 25), end: date(year - 5, 12, 26), isAllDay: true,
          recurrence: "FREQ=YEARLY"),
        E(
          id: "ev-new-year", calendarID: "cal-holidays", title: "New Year's Day",
          start: date(year - 5, 1, 1), end: date(year - 5, 1, 2), isAllDay: true,
          recurrence: "FREQ=YEARLY"),
        E(
          id: "ev-epiphany", calendarID: "cal-holidays", title: "Epiphany",
          start: date(year - 5, 1, 6), end: date(year - 5, 1, 7), isAllDay: true,
          recurrence: "FREQ=YEARLY"),
        E(
          id: "ev-bday-ana", calendarID: "cal-birthdays", title: "Ana's birthday",
          start: birthday(3, born: 1990), end: nextDay(birthday(3, born: 1990)), isAllDay: true,
          availability: .free, recurrence: "FREQ=YEARLY"),
        E(
          id: "ev-bday-luis", calendarID: "cal-birthdays", title: "Luis's birthday",
          start: birthday(20, born: 1985), end: nextDay(birthday(20, born: 1985)), isAllDay: true,
          availability: .free, recurrence: "FREQ=YEARLY"),
        E(
          id: "ev-bday-mum", calendarID: "cal-birthdays", title: "Mum's birthday",
          start: birthday(45, born: 1958), end: nextDay(birthday(45, born: 1958)), isAllDay: true,
          availability: .free, recurrence: "FREQ=YEARLY"),
      ])
  }
}
