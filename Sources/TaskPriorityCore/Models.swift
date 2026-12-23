import Foundation

/// An area of responsibility, such as work or personal life.
public struct Area: Identifiable, Hashable, Sendable {
  public enum Kind: String, Sendable, Codable { case work, personal, freeTime }

  public var id: UUID
  public var name: String
  public var kind: Kind
  /// Hours per week the owner plans to spend in this area (capacity, Q14; free time target, Q17).
  public var weeklyHours: Double

  public init(id: UUID = UUID(), name: String, kind: Kind, weeklyHours: Double) {
    self.id = id
    self.name = name
    self.kind = kind
    self.weeklyHours = weeklyHours
  }
}

extension Calendar {
  /// `minute` minutes after midnight on `day`, by the clock, so a day with a daylight-saving
  /// change still gets the right time. 24 * 60 is the next day's midnight.
  public func date(atMinute minute: Int, of day: Date) -> Date? {
    guard let base = date(byAdding: .day, value: minute / (24 * 60), to: startOfDay(for: day))
    else { return nil }
    let rest = minute % (24 * 60)
    return date(bySettingHour: rest / 60, minute: rest % 60, second: 0, of: base)
  }
}

/// When a project is actionable (C5): weekly on some days and times, or within a date interval.
public enum AvailabilityWindow: Hashable, Sendable, Codable {
  /// `weekdays` uses `Calendar` numbering (1 = Sunday). Minutes count from midnight; `end` is exclusive.
  case weekly(weekdays: Set<Int>, startMinute: Int, endMinute: Int)
  case interval(DateInterval)

  public func contains(_ date: Date, calendar: Calendar) -> Bool {
    switch self {
    case .interval(let interval):
      return interval.contains(date)
    case .weekly(let weekdays, let start, let end):
      let parts = calendar.dateComponents([.weekday, .hour, .minute], from: date)
      let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
      return weekdays.contains(parts.weekday ?? 0) && minute >= start && minute < end
    }
  }

  /// The earliest moment in `range` when the window is open, if any. Checked per minute boundary.
  func firstOpening(in range: DateInterval, calendar: Calendar) -> Date? {
    switch self {
    case .interval(let interval):
      guard let overlap = interval.intersection(with: range), overlap.duration > 0 else {
        return nil
      }
      return overlap.start
    case .weekly(let weekdays, let start, _):
      if contains(range.start, calendar: calendar) { return range.start }
      var day = calendar.startOfDay(for: range.start)
      while day < range.end {
        if weekdays.contains(calendar.component(.weekday, from: day)),
          // By the clock, so a day with a daylight-saving change still opens at the right time.
          let opening = calendar.date(
            bySettingHour: start / 60, minute: start % 60, second: 0, of: day),
          opening >= range.start, opening < range.end
        {
          return opening
        }
        guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
        day = next
      }
      return nil
    }
  }
}

public struct Project: Identifiable, Hashable, Sendable {
  public enum Status: String, Sendable, Codable { case active, someday, done }

  public var id: UUID
  public var name: String
  public var areaID: UUID
  /// Target share of the area's weekly hours, 0...1 (Q10).
  public var share: Double
  public var status: Status
  /// Empty means always actionable.
  public var windows: [AvailabilityWindow]
  /// The one goal this project serves most, if any. The engine ignores it; the reviews use it.
  public var goalID: UUID?

  public init(
    id: UUID = UUID(), name: String, areaID: UUID, share: Double, status: Status = .active,
    windows: [AvailabilityWindow] = [], goalID: UUID? = nil
  ) {
    self.id = id
    self.name = name
    self.areaID = areaID
    self.share = share
    self.status = status
    self.windows = windows
    self.goalID = goalID
  }

  public func isOpen(at date: Date, calendar: Calendar) -> Bool {
    windows.isEmpty || windows.contains { $0.contains(date, calendar: calendar) }
  }
}

/// Minutes estimate as a range (Q13).
public struct EstimateRange: Hashable, Sendable {
  public var min: Int
  public var likely: Int
  public var max: Int

  public init(min: Int, likely: Int, max: Int) {
    precondition(min <= likely && likely <= max, "estimate range must be ordered")
    self.min = min
    self.likely = likely
    self.max = max
  }
}

public struct TaskItem: Identifiable, Hashable, Sendable {
  public enum Status: String, Sendable, Codable {
    case inbox, next, waiting, someday, done, dropped
  }

  /// How a reminder with a time of day behaves (R4-Q1).
  public enum TimedKind: String, Sendable, Codable {
    /// Hidden until its time, then briefly boosted. Never missed.
    case cue
    /// Behaves like a calendar commitment; goes to Missed if not done that day.
    case appointment
  }

  public var id: UUID
  public var title: String
  public var areaID: UUID
  public var projectID: UUID?
  public var status: Status
  public var createdAt: Date
  public var deferUntil: Date?
  public var snoozedUntil: Date?
  /// A real deadline. Rare by design (C8).
  public var deadline: Date?
  public var time: Date?
  public var timedKind: TimedKind
  public var estimate: EstimateRange?
  /// Order from the latest FVP planning (Q12); lower comes first.
  public var planRank: Int?

  public init(
    id: UUID = UUID(), title: String, areaID: UUID, projectID: UUID? = nil,
    status: Status = .next, createdAt: Date, deferUntil: Date? = nil, snoozedUntil: Date? = nil,
    deadline: Date? = nil, time: Date? = nil, timedKind: TimedKind = .cue,
    estimate: EstimateRange? = nil, planRank: Int? = nil
  ) {
    self.id = id
    self.title = title
    self.areaID = areaID
    self.projectID = projectID
    self.status = status
    self.createdAt = createdAt
    self.deferUntil = deferUntil
    self.snoozedUntil = snoozedUntil
    self.deadline = deadline
    self.time = time
    self.timedKind = timedKind
    self.estimate = estimate
    self.planRank = planRank
  }

  var isAppointment: Bool { time != nil && timedKind == .appointment }
}

/// Identifies one occurrence of a calendar series. Stable when the occurrence is moved (M0 spike 1).
public struct OccurrenceKey: Hashable, Sendable {
  /// External identifier without any `/RID=` suffix.
  public var seriesID: String
  /// The original occurrence date, unchanged when the occurrence is moved.
  public var occurrenceDate: Date

  public init(externalIdentifier: String, occurrenceDate: Date) {
    self.seriesID = externalIdentifier.components(separatedBy: "/RID=").first ?? externalIdentifier
    self.occurrenceDate = occurrenceDate
  }
}

public struct CalendarEvent: Hashable, Sendable {
  public enum Availability: String, Sendable, Codable { case busy, free, tentative, unavailable }

  public var key: OccurrenceKey
  public var title: String
  public var calendarID: String
  public var start: Date
  public var end: Date
  public var isAllDay: Bool
  public var availability: Availability
  public var isCancelled: Bool
  public var isDeclined: Bool
  /// From Calendar's travel time or a Maps estimate; nil when unknown.
  public var travelMinutes: Int?
  /// Part of a repeating series; onboarding offers these for classification (C27).
  public var isRecurring: Bool

  public init(
    key: OccurrenceKey, title: String, calendarID: String, start: Date, end: Date,
    isAllDay: Bool = false, availability: Availability = .busy, isCancelled: Bool = false,
    isDeclined: Bool = false, travelMinutes: Int? = nil, isRecurring: Bool = false
  ) {
    self.key = key
    self.title = title
    self.calendarID = calendarID
    self.start = start
    self.end = end
    self.isAllDay = isAllDay
    self.availability = availability
    self.isCancelled = isCancelled
    self.isDeclined = isDeclined
    self.travelMinutes = travelMinutes
    self.isRecurring = isRecurring
  }
}

/// How the owner classified a calendar series during onboarding (C27). Stored in SQLite only.
public enum EventClassification: String, Sendable, Codable, CaseIterable {
  case timeOff, birthday, anniversary, busy, info, ignore
}

/// Done or skipped marks on calendar occurrences (C23).
public enum OccurrenceMark: String, Sendable, Codable { case done, skipped }
