import Foundation
import TaskPriorityCore
import TaskPriorityStore

/// A Reminders list or a calendar.
public struct ReminderListInfo: Codable, Hashable, Sendable {
  public var id: String
  public var title: String
  public var source: String

  public init(id: String, title: String, source: String) {
    self.id = id
    self.title = title
    self.source = source
  }
}

public struct ReminderRestoreResult: Sendable {
  public struct Restored: Sendable, Hashable {
    public var title: String
    /// The list it was recreated in.
    public var list: String

    public init(title: String, list: String) {
      self.title = title
      self.list = list
    }
  }
  /// Old identifier → identifier of the recreated reminder.
  public var mapping: [String: String]
  /// Every recreated reminder, in snapshot order, for the summary shown after a restore.
  public var restored: [Restored]
  /// Reminders recreated without their repeat rule (EventKit cannot parse RRULE text).
  public var recurrenceDropped: [String]
  public var listsCreated: [String]

  public init(
    mapping: [String: String] = [:], restored: [Restored] = [], recurrenceDropped: [String] = [],
    listsCreated: [String] = []
  ) {
    self.mapping = mapping
    self.restored = restored
    self.recurrenceDropped = recurrenceDropped
    self.listsCreated = listsCreated
  }
}

/// Only the data needed for a Maps arrival estimate, detached from the event store.
public struct TravelDestination: Sendable {
  let key: OccurrenceKey
  let arrival: Date
  let latitude: Double
  let longitude: Double
}

/// What the app uses of Reminders and Calendar. `EventKitBridge` is the real one; `FakeBridge`
/// keeps a fake data set in a JSON file so development builds never touch the owner's data.
public protocol RemindersBridge: ReminderWriter {
  var hasRemindersAccess: Bool { get }
  var hasCalendarAccess: Bool { get }
  func requestAccess() async throws
  func reminderLists() -> [ReminderListInfo]
  func calendars() -> [ReminderListInfo]
  /// Every reminder in `listIDs` (all lists when nil), open and completed.
  func reminderEntries(listIDs: Set<String>?) async -> [ReminderEntry]
  /// Whether the reminder repeats, which makes its task a routine.
  func isRepeating(id: String) -> Bool
  /// Event occurrences overlapping `interval`.
  func events(in interval: DateInterval, calendarIDs: Set<String>?) -> [CalendarEvent]
  /// Timed events starting strictly inside the interval without a manual travel time.
  func travelDestinations(in interval: DateInterval) -> [TravelDestination]
  /// Creates a weekly recurring reminder with an alarm at `minute` on `weekdays` (1 = Sunday),
  /// unless an open reminder with that title is already in the list. Used for the Rituals list.
  func createRecurringReminder(
    title: String, listID: String, weekdays: Set<Int>, minute: Int, now: Date) throws
  /// Deletes a list that holds no reminders, open or completed; throws otherwise. Only called
  /// after the owner confirms in the UI (plan section 6). There is no way to delete a reminder.
  func removeEmptyList(id: String) async throws
  func snapshot(reason: String, at now: Date) async -> ReminderSnapshot
  /// Recreates every reminder in `snapshot` that no longer exists. See `EventKitBridge`.
  func restoreMissing(from snapshot: ReminderSnapshot) throws -> ReminderRestoreResult
  func refreshSourcesIfNecessary()
  /// Calls `onChange` after every change to reminders or events. Keep the returned token.
  func observeChanges(_ onChange: @escaping @Sendable () -> Void) -> any NSObjectProtocol
}

extension RemindersBridge {
  public func reminderEntries() async -> [ReminderEntry] {
    await reminderEntries(listIDs: nil)
  }

  public func events(in interval: DateInterval) -> [CalendarEvent] {
    events(in: interval, calendarIDs: nil)
  }

  public func createRecurringReminder(
    title: String, listID: String, weekdays: Set<Int>, minute: Int
  ) throws {
    try createRecurringReminder(
      title: title, listID: listID, weekdays: weekdays, minute: minute, now: Date())
  }
}

/// Date components as stored in snapshots and fake data, such as `["year": 2026, "month": 12]`.
enum ComponentsCoding {
  static func dictionary(_ components: DateComponents?) -> [String: Int]? {
    guard let components else { return nil }
    var result: [String: Int] = [:]
    for (key, value) in [
      ("year", components.year), ("month", components.month), ("day", components.day),
      ("hour", components.hour), ("minute", components.minute),
      ("second", components.second),
    ] {
      if let value { result[key] = value }
    }
    if let zone = components.timeZone { result["secondsFromGMT"] = zone.secondsFromGMT() }
    return result
  }

  static func components(_ values: [String: Int]?) -> DateComponents? {
    guard let values else { return nil }
    var components = DateComponents(
      year: values["year"], month: values["month"], day: values["day"], hour: values["hour"],
      minute: values["minute"], second: values["second"])
    if let offset = values["secondsFromGMT"] {
      components.timeZone = TimeZone(secondsFromGMT: offset)
    }
    return components
  }

  /// A reminder's due date as task-priority reads it: with a time it is the task's time,
  /// without one the task's Not before date, from the start of that day.
  static func due(_ components: DateComponents?, calendar: Calendar = .current)
    -> ReminderEntry.Due?
  {
    guard let components, let date = calendar.date(from: components) else { return nil }
    if components.hour != nil { return .time(date) }
    return .day(calendar.startOfDay(for: date))
  }
}

/// The first time after `now` that is `minute` minutes into a day in `weekdays` (1 = Sunday),
/// or `now` when there is none within a week.
func firstOccurrence(
  weekdays: Set<Int>, minute: Int, after now: Date, calendar: Calendar = .current
) -> Date {
  var day = calendar.startOfDay(for: now)
  for _ in 0..<8 {
    let candidate = calendar.date(byAdding: .minute, value: minute, to: day)!
    if weekdays.contains(calendar.component(.weekday, from: day)), candidate > now {
      return candidate
    }
    day = calendar.date(byAdding: .day, value: 1, to: day)!
  }
  return now
}
