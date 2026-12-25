import Foundation

/// A repeating or all-day calendar series as onboarding shows it for classification.
public struct CalendarSeries: Identifiable, Hashable, Sendable {
  public var id: String
  public var title: String
  public var calendarID: String
  public var isAllDay: Bool
  public var occurrences: Int
  /// The next occurrence, or the first one when every occurrence is past.
  public var next: Date
  /// Start of every day an all-day series covers; empty for timed series.
  public var days: Set<Date>

  public init(
    id: String, title: String, calendarID: String, isAllDay: Bool, occurrences: Int, next: Date,
    days: Set<Date> = []
  ) {
    self.id = id
    self.title = title
    self.calendarID = calendarID
    self.isAllDay = isAllDay
    self.occurrences = occurrences
    self.next = next
    self.days = days
  }

  /// Groups the recurring and all-day events among `events` into series, all-day first. An
  /// all-day event's days are counted only inside `window`, the span the events were read for.
  public static func group(
    _ events: [CalendarEvent], now: Date, calendar: Calendar, window: DateInterval? = nil
  ) -> [CalendarSeries] {
    let relevant = events.filter { $0.isAllDay || $0.isRecurring }
    return Dictionary(grouping: relevant, by: \.key.seriesID).compactMap { id, group in
      guard let first = group.min(by: { $0.start < $1.start }) else { return nil }
      let upcoming = group.filter { $0.end > now }.min { $0.start < $1.start } ?? first
      var days = Set<Date>()
      if first.isAllDay {
        for event in group {
          // An invite spanning centuries would otherwise add every one of its days.
          var day = calendar.startOfDay(for: max(event.start, window?.start ?? event.start))
          let end = min(event.end, window?.end ?? event.end)
          repeat {
            days.insert(day)
            // Back to midnight each step, as a day after a midnight DST change starts at 01:00.
            day = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: day)!)
          } while day < end
        }
      }
      return CalendarSeries(
        id: id, title: first.title, calendarID: first.calendarID, isAllDay: first.isAllDay,
        occurrences: group.count, next: upcoming.start, days: days)
    }
    .sorted { ($0.isAllDay ? 0 : 1, $0.title) < ($1.isAllDay ? 0 : 1, $1.title) }
  }

  /// All-day series in other calendars that share a day with this one: candidates for the same
  /// occasion filed twice, such as a holiday in both a work and a national holidays calendar.
  public func sameDayCandidates(in all: [CalendarSeries]) -> [CalendarSeries] {
    guard isAllDay else { return [] }
    return all.filter {
      $0.isAllDay && $0.id != id && $0.calendarID != calendarID && !$0.days.isDisjoint(with: days)
    }
  }
}

extension EventClassification {
  /// A default from a name that says what it is: holidays and time off, birthdays, anniversaries.
  /// Onboarding prefills entries from their own name only, for review. A calendar's name is not
  /// enough: holiday calendars also hold observances such as Valentine's Day, and EventKit marks
  /// them no differently, so for a whole calendar the owner decides with "Mark all as…".
  public static func suggested(name: String) -> EventClassification? {
    let lower = name.lowercased()
    let words = Set(lower.split { !$0.isLetter }.map(String.init))
    func any(_ terms: [String]) -> Bool { terms.contains { words.contains($0) } }
    if any(["birthday", "birthdays", "bday", "cumpleaños", "cumple", "cumpleanos"])
      || lower.contains("b-day")
    {
      return .birthday
    }
    if any(["anniversary", "anniversaries", "aniversario", "aniversarios"]) { return .anniversary }
    if any([
      "holiday", "holidays", "vacation", "vacations", "vacaciones", "festivo", "festivos",
      "feriado", "feriados", "pto", "ooo",
    ]) || lower.contains("time off") || lower.contains("day off") || lower.contains("days off")
      || lower.contains("out of office")
    {
      return .timeOff
    }
    return nil
  }
}
