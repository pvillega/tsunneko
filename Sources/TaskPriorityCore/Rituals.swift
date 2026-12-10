import Foundation

/// Planning rituals shown as skippable banners (C11, C12, Q18).
public struct Ritual: Hashable, Sendable {
  public enum Kind: String, Sendable, CaseIterable {
    case dailyPlanning, shutdown, weeklyReview, annualReview
  }

  public var kind: Kind
  /// `Calendar` weekdays (1 = Sunday) the ritual triggers on.
  public var weekdays: Set<Int>
  /// Minutes after midnight.
  public var minute: Int
  /// Hours the banner stays before it goes away until the next trigger.
  public var expiryHours: Double
  /// Set for a yearly ritual: it triggers on this date, and `weekdays` is ignored.
  public var yearly: MonthDay?

  public init(
    kind: Kind, weekdays: Set<Int>, minute: Int, expiryHours: Double, yearly: MonthDay? = nil
  ) {
    self.kind = kind
    self.weekdays = weekdays
    self.minute = minute
    self.expiryHours = expiryHours
    self.yearly = yearly
  }

  /// Defaults from Q18: daily banners last 4 hours, the Weekly Review 2 days.
  public static func dailyPlanning(weekdays: Set<Int> = [2, 3, 4, 5, 6], minute: Int = 9 * 60)
    -> Ritual
  { Ritual(kind: .dailyPlanning, weekdays: weekdays, minute: minute, expiryHours: 4) }

  public static func shutdown(weekdays: Set<Int> = [2, 3, 4, 5, 6], minute: Int = 17 * 60 + 30)
    -> Ritual
  { Ritual(kind: .shutdown, weekdays: weekdays, minute: minute, expiryHours: 4) }

  public static func weeklyReview(weekday: Int = 6, minute: Int = 15 * 60) -> Ritual {
    Ritual(kind: .weeklyReview, weekdays: [weekday], minute: minute, expiryHours: 48)
  }

  /// The Annual Review: once a year on `date` (1 January by default); the banner stays 14 days.
  public static func annualReview(date: MonthDay = .newYear, minute: Int = 9 * 60) -> Ritual {
    Ritual(kind: .annualReview, weekdays: [], minute: minute, expiryHours: 14 * 24, yearly: date)
  }

  /// The latest trigger at or before `now`, looking back at most two weeks (a year for a yearly
  /// ritual).
  public func lastTrigger(before now: Date, calendar: Calendar) -> Date? {
    if let yearly {
      let year = calendar.component(.year, from: now)
      for candidate in [year, year - 1] {
        let day = yearly.date(in: candidate, calendar: calendar)
        if let trigger = calendar.date(byAdding: .minute, value: minute, to: day), trigger <= now {
          return trigger
        }
      }
      return nil
    }
    var day = calendar.startOfDay(for: now)
    for _ in 0..<15 {
      if weekdays.contains(calendar.component(.weekday, from: day)),
        let trigger = calendar.date(byAdding: .minute, value: minute, to: day), trigger <= now
      {
        return trigger
      }
      day = calendar.date(byAdding: .day, value: -1, to: day)!
    }
    return nil
  }

  /// The trigger whose banner should show now, or nil. A banner shows from its trigger until it
  /// expires, unless the owner did or skipped the ritual after that trigger (`lastActed`).
  public func dueTrigger(now: Date, lastActed: Date?, calendar: Calendar) -> Date? {
    guard let trigger = lastTrigger(before: now, calendar: calendar),
      now < trigger.addingTimeInterval(expiryHours * 3600)
    else { return nil }
    if let lastActed, lastActed >= trigger { return nil }
    return trigger
  }
}
