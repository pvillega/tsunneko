import Foundation

/// A repeat rule in the shape EventKit can build: an iCalendar RRULE with FREQ (daily, weekly,
/// monthly or yearly), INTERVAL, BYDAY with optional ordinals, BYMONTHDAY, BYMONTH, BYWEEKNO,
/// BYYEARDAY, BYSETPOS and an end (COUNT or UNTIL). Snapshots store the rule as RRULE text, and
/// restore parses it back, because EventKit has no initializer that takes RRULE text.
public struct RecurrenceRule: Hashable, Sendable {
  public enum Frequency: String, Sendable {
    case daily = "DAILY"
    case weekly = "WEEKLY"
    case monthly = "MONTHLY"
    case yearly = "YEARLY"
  }

  /// A BYDAY entry. `weekday` uses `Calendar` numbering (1 = Sunday); `week` is the ordinal, such
  /// as 2 in "2TU" (second Tuesday) or -1 in "-1FR" (last Friday), and 0 for every such weekday.
  public struct Day: Hashable, Sendable {
    public var weekday: Int
    public var week: Int

    public init(weekday: Int, week: Int = 0) {
      self.weekday = weekday
      self.week = week
    }
  }

  public enum End: Hashable, Sendable {
    case count(Int)
    case until(Date)
  }

  public static let dayCodes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]

  public var frequency: Frequency
  public var interval: Int
  public var days: [Day]
  public var monthDays: [Int]
  public var months: [Int]
  public var weeksOfYear: [Int]
  public var yearDays: [Int]
  public var setPositions: [Int]
  public var end: End?

  public init(
    frequency: Frequency, interval: Int = 1, days: [Day] = [], monthDays: [Int] = [],
    months: [Int] = [], weeksOfYear: [Int] = [], yearDays: [Int] = [], setPositions: [Int] = [],
    end: End? = nil
  ) {
    self.frequency = frequency
    self.interval = interval
    self.days = days
    self.monthDays = monthDays
    self.months = months
    self.weeksOfYear = weeksOfYear
    self.yearDays = yearDays
    self.setPositions = setPositions
    self.end = end
  }

  /// Parses bare RRULE text (`FREQ=WEEKLY;BYDAY=MO`), text after `RRULE:`, or an
  /// `EKRecurrenceRule` description (`EKRecurrenceRule <0x…> RRULE FREQ=…`). A local or date-only
  /// UNTIL is read in `timeZone`; a date-only one includes that whole day. WKST is ignored, since
  /// EventKit adds it itself. Returns nil for anything EventKit cannot build, such as FREQ=HOURLY
  /// or BYHOUR, and for malformed values.
  public init?(_ text: String, timeZone: TimeZone = .current) {
    struct Invalid: Error {}
    var body = Substring(text)
    if let marker = body.range(of: "RRULE") {
      body = body[marker.upperBound...].drop { $0 == " " || $0 == ":" }
    }
    var fields: [String: String] = [:]
    for part in body.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ";") {
      let pair = part.split(separator: "=", maxSplits: 1).map { String($0).uppercased() }
      guard pair.count == 2, fields[pair[0]] == nil else { return nil }
      fields[pair[0]] = pair[1]
    }
    func numbers(_ key: String, in range: ClosedRange<Int>) throws -> [Int] {
      guard let value = fields.removeValue(forKey: key) else { return [] }
      return try value.split(separator: ",", omittingEmptySubsequences: false).map {
        guard let number = Int($0), range.contains(number), number != 0 else { throw Invalid() }
        return number
      }
    }
    guard let frequency = fields.removeValue(forKey: "FREQ").flatMap(Frequency.init) else {
      return nil
    }
    self.frequency = frequency
    fields["WKST"] = nil
    do {
      let interval = try numbers("INTERVAL", in: 1...Int.max)
      let count = try numbers("COUNT", in: 1...Int.max)
      guard interval.count <= 1, count.count <= 1 else { throw Invalid() }
      self.interval = interval.first ?? 1
      let byDay = fields.removeValue(forKey: "BYDAY")?.split(
        separator: ",", omittingEmptySubsequences: false)
      days = try (byDay ?? []).map { item in
        let ordinal = item.dropLast(2)
        guard let index = Self.dayCodes.firstIndex(of: String(item.suffix(2))),
          let week = ordinal.isEmpty ? 0 : Int(ordinal), (-53...53).contains(week),
          ordinal.isEmpty || week != 0
        else { throw Invalid() }
        return Day(weekday: index + 1, week: week)
      }
      monthDays = try numbers("BYMONTHDAY", in: -31...31)
      months = try numbers("BYMONTH", in: 1...12)
      weeksOfYear = try numbers("BYWEEKNO", in: -53...53)
      yearDays = try numbers("BYYEARDAY", in: -366...366)
      setPositions = try numbers("BYSETPOS", in: -366...366)
      let until = fields.removeValue(forKey: "UNTIL")
      if let count = count.first {
        end = .count(count)
      } else if let until {
        guard let date = Self.date(until, timeZone: timeZone) else { throw Invalid() }
        end = .until(date)
      } else {
        end = nil
      }
      guard fields.isEmpty else { throw Invalid() }
    } catch {
      return nil
    }
  }

  /// RRULE text in the order EventKit writes it, with UNTIL in UTC.
  public var text: String {
    var parts = ["FREQ=\(frequency.rawValue)", "INTERVAL=\(interval)"]
    switch end {
    case .count(let count): parts.append("COUNT=\(count)")
    case .until(let date): parts.append("UNTIL=\(Self.utcText(date))")
    case nil: break
    }
    if !days.isEmpty {
      let codes = days.map { ($0.week == 0 ? "" : "\($0.week)") + Self.dayCodes[$0.weekday - 1] }
      parts.append("BYDAY=\(codes.joined(separator: ","))")
    }
    for (key, values) in [
      ("BYMONTHDAY", monthDays), ("BYMONTH", months), ("BYWEEKNO", weeksOfYear),
      ("BYYEARDAY", yearDays), ("BYSETPOS", setPositions),
    ] where !values.isEmpty {
      parts.append("\(key)=\(values.map(String.init).joined(separator: ","))")
    }
    return parts.joined(separator: ";")
  }

  private static let utc = TimeZone(identifier: "UTC")!

  /// Reads `yyyyMMdd'T'HHmmss'Z'` (UTC), `yyyyMMdd'T'HHmmss` (in `timeZone`) or `yyyyMMdd`.
  private static func date(_ text: String, timeZone: TimeZone) -> Date? {
    let isUTC = text.hasSuffix("Z")
    let chars = Array(isUTC ? text.dropLast() : Substring(text))
    func number(_ from: Int, _ length: Int) -> Int? {
      guard chars.count >= from + length else { return nil }
      let digits = chars[from..<from + length]
      return digits.allSatisfy { $0.isASCII && $0.isNumber } ? Int(String(digits)) : nil
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = isUTC ? utc : timeZone
    var components = DateComponents(year: number(0, 4), month: number(4, 2), day: number(6, 2))
    if chars.count == 15, chars[8] == "T" {
      components.hour = number(9, 2)
      components.minute = number(11, 2)
      components.second = number(13, 2)
      guard components.hour != nil, components.minute != nil, components.second != nil else {
        return nil
      }
    } else if chars.count != 8 || isUTC {
      return nil
    }
    guard components.year != nil, components.month != nil, components.day != nil,
      components.isValidDate(in: calendar), let date = calendar.date(from: components)
    else { return nil }
    if components.hour != nil { return date }
    return calendar.date(byAdding: .day, value: 1, to: date)!.addingTimeInterval(-1)
  }

  private static func utcText(_ date: Date) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
    func pad(_ value: Int?, _ width: Int) -> String {
      let digits = String(value ?? 0)
      return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }
    return pad(c.year, 4) + pad(c.month, 2) + pad(c.day, 2) + "T" + pad(c.hour, 2)
      + pad(c.minute, 2) + pad(c.second, 2) + "Z"
  }
}

extension ReminderSnapshot.Reminder {
  /// The repeat rules a restore can rebuild, or nil when a rule does not parse or a repeating
  /// reminder has no due date, which EventKit refuses to save (EKErrorDomain code 18).
  public var restorableRules: [RecurrenceRule]? {
    let rules = recurrenceRules.compactMap { RecurrenceRule($0) }
    guard rules.count == recurrenceRules.count, rules.isEmpty || dueDateComponents != nil else {
      return nil
    }
    return rules
  }
}
