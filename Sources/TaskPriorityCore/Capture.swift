import Foundation

/// What quick capture understood from one line (D5, R3-Q4). The app shows it as a preview before adding.
public struct CaptureParse: Hashable, Sendable {
  public var title: String
  /// From `#name`: matched to a project when one has that name (spaces may be written as `-` or `_`).
  public var projectID: UUID?
  /// From `@name`: matched to an area.
  public var areaID: UUID?
  /// A date without a time defers the item to that day.
  public var deferUntil: Date?
  /// A time of day makes it a timed item (a cue unless clarified as an appointment).
  public var time: Date?
  /// After "due": a real deadline (rare, C8).
  public var deadline: Date?
  /// Tags such as `#gardn` that matched nothing, kept in the title.
  public var unmatched: [String]
  /// The phrases that were understood, for the preview.
  public var recognized: [String]
}

/// A small grammar for quick capture: dates, times, `#project` and `@area`. No LLM call (D5).
public struct CaptureParser: Sendable {
  public var calendar: Calendar
  public var areas: [Area]
  public var projects: [Project]

  public init(calendar: Calendar, areas: [Area], projects: [Project]) {
    self.calendar = calendar
    self.areas = areas
    self.projects = projects
  }

  /// One item per non-empty line, so a pasted list becomes one item per line. List bullets are removed.
  public func parseList(_ text: String, now: Date) -> [CaptureParse] {
    text.split(whereSeparator: \.isNewline).compactMap { line in
      var line = line.trimmingCharacters(in: .whitespaces)
      for bullet in ["- [ ] ", "- ", "* ", "• "] where line.hasPrefix(bullet) {
        line.removeFirst(bullet.count)
      }
      line = line.trimmingCharacters(in: .whitespaces)
      return line.isEmpty ? nil : parse(line, now: now)
    }
  }

  public func parse(_ line: String, now: Date) -> CaptureParse {
    var words = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
    var result = CaptureParse(
      title: "", projectID: nil, areaID: nil, deferUntil: nil, time: nil, deadline: nil,
      unmatched: [], recognized: [])
    var day: Date?
    var minute: Int?
    var due = false
    var keep = [Bool](repeating: true, count: words.count)
    func previous(_ index: Int) -> String {
      index > 0 ? words[index - 1].lowercased().trimmingCharacters(in: .punctuationCharacters) : ""
    }

    var index = 0
    while index < words.count {
      let word = words[index]
      let lower = word.lowercased().trimmingCharacters(in: .punctuationCharacters)
      if word.hasPrefix("#"), word.count > 1 {
        if let project = Self.match(String(word.dropFirst()), in: projects.map { ($0.id, $0.name) })
        {
          result.projectID = project
          result.areaID = projects.first { $0.id == project }?.areaID ?? result.areaID
          result.recognized.append(word)
          keep[index] = false
        } else {
          result.unmatched.append(word)
        }
      } else if word.hasPrefix("@"), word.count > 1,
        let area = Self.match(String(word.dropFirst()), in: areas.map { ($0.id, $0.name) })
      {
        result.areaID = area
        result.recognized.append(word)
        keep[index] = false
      } else if lower == "due", index + 1 < words.count,
        Self.day(
          words[index + 1].lowercased().trimmingCharacters(in: .punctuationCharacters), now: now,
          calendar: calendar) != nil
      {
        due = true
        keep[index] = false
      } else if let parsed = Self.day(lower, now: now, calendar: calendar),
        !Self.everydayWords.contains(lower) || ["due", "on"].contains(previous(index))
      {
        day = parsed
        keep[index] = false
        if previous(index) == "on" {
          keep[index - 1] = false
          result.recognized.append("\(words[index - 1]) \(word)")
        } else {
          result.recognized.append(word)
        }
      } else if lower == "at", index + 1 < words.count, let parsed = Self.time(words[index + 1]) {
        minute = parsed
        result.recognized.append("at \(words[index + 1])")
        keep[index] = false
        keep[index + 1] = false
        index += 1
      } else if let parsed = Self.time(word) {
        minute = parsed
        result.recognized.append(word)
        keep[index] = false
      }
      index += 1
    }
    words = zip(words, keep).filter(\.1).map(\.0)
    result.title = words.joined(separator: " ")

    if day != nil || minute != nil {
      let baseDay = day ?? calendar.startOfDay(for: now)
      if let minute {
        var date = calendar.date(atMinute: minute, of: baseDay)!
        // A bare time already past today means tomorrow.
        if day == nil && date <= now { date = calendar.date(byAdding: .day, value: 1, to: date)! }
        if due { result.deadline = date } else { result.time = date }
      } else if due {
        result.deadline = calendar.date(byAdding: .day, value: 1, to: baseDay)!.addingTimeInterval(
          -1)
      } else {
        result.deferUntil = baseDay
      }
    }
    return result
  }

  static func match(_ token: String, in candidates: [(UUID, String)]) -> UUID? {
    func normalize(_ text: String) -> String {
      text.lowercased().replacingOccurrences(of: "-", with: " ")
        .replacingOccurrences(of: "_", with: " ")
        .trimmingCharacters(in: .punctuationCharacters)
    }
    let wanted = normalize(token)
    if let exact = candidates.first(where: { normalize($0.1) == wanted }) { return exact.0 }
    let prefixed = candidates.filter { normalize($0.1).hasPrefix(wanted) }
    return prefixed.count == 1 ? prefixed[0].0 : nil
  }

  /// Short weekday forms that are also everyday words ("sun cream", "sat nav", "wed"): a day only
  /// after "due" or "on".
  static let everydayWords: Set<String> = ["sun", "sat", "wed"]

  static let weekdays = [
    "sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday",
  ]

  /// today, tomorrow, a weekday name or its first three letters (the next one, today included), or YYYY-MM-DD.
  static func day(_ word: String, now: Date, calendar: Calendar) -> Date? {
    let today = calendar.startOfDay(for: now)
    switch word {
    case "today": return today
    case "tomorrow", "tmr": return calendar.date(byAdding: .day, value: 1, to: today)
    default: break
    }
    if let index = weekdays.firstIndex(where: {
      $0 == word || (word.count == 3 && $0.hasPrefix(word))
    }
    ) {
      let current = calendar.component(.weekday, from: today) - 1
      let ahead = (index - current + 7) % 7
      return calendar.date(byAdding: .day, value: ahead, to: today)
    }
    let parts = word.split(separator: "-").compactMap { Int($0) }
    if parts.count == 3, word.count == 10,
      let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    {
      // A day the month doesn't have, such as 2027-02-30, would roll over into the next month.
      let found = calendar.dateComponents([.year, .month, .day], from: date)
      guard found.year == parts[0], found.month == parts[1], found.day == parts[2] else {
        return nil
      }
      return date
    }
    return nil
  }

  /// 9am, 9:30pm, 21:00 → minutes after midnight. A bare number or "12.50" is not a time.
  static func time(_ word: String) -> Int? {
    var text = word.lowercased().trimmingCharacters(in: .punctuationCharacters)
    var offset = 0
    var hasSuffix = false
    if text.hasSuffix("am") || text.hasSuffix("pm") {
      hasSuffix = true
      if text.hasSuffix("pm") { offset = 12 }
      text.removeLast(2)
    }
    let parts = text.split(separator: ":").map(String.init)
    guard (1...2).contains(parts.count), hasSuffix || parts.count == 2,
      let hour = Int(parts[0]),
      // ASCII digits only: Int("-1") would let "0:-1" through as minute -1, and Int("٣٠") is nil.
      // split leaves out empty parts, so each part has at least one digit.
      parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } })
    else { return nil }
    let minute = parts.count == 2 ? Int(parts[1])! : 0
    guard minute < 60, parts.count == 1 || parts[1].count == 2 else { return nil }
    if hasSuffix {
      guard (1...12).contains(hour) else { return nil }
      return ((hour % 12) + offset) * 60 + minute
    }
    guard hour < 24 else { return nil }
    return hour * 60 + minute
  }
}
