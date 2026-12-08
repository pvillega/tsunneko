import Foundation
import TaskPriorityCore
import TaskPriorityStore

/// Reminders and calendars for development builds, kept in one JSON file that can be edited by hand.
public struct FakeData: Codable, Hashable, Sendable {
  public struct Reminder: Codable, Hashable, Sendable {
    public var id: String
    public var listID: String
    public var title: String
    public var notes: String
    public var isCompleted: Bool
    public var completionDate: Date?
    /// Due date components, as in snapshots: `["year": 2026, "month": 12, "day": 9, "hour": 10]`.
    /// Without an hour the reminder is due on that day.
    public var due: [String: Int]?
    /// iCalendar RRULE text, such as `FREQ=WEEKLY;BYDAY=SU`.
    public var recurrence: String?
    public var creationDate: Date?

    public init(
      id: String, listID: String, title: String, notes: String = "", isCompleted: Bool = false,
      completionDate: Date? = nil, due: [String: Int]? = nil, recurrence: String? = nil,
      creationDate: Date? = nil
    ) {
      self.id = id
      self.listID = listID
      self.title = title
      self.notes = notes
      self.isCompleted = isCompleted
      self.completionDate = completionDate
      self.due = due
      self.recurrence = recurrence
      self.creationDate = creationDate
    }
  }

  public struct Event: Codable, Hashable, Sendable {
    public var id: String
    public var calendarID: String
    public var title: String
    /// The first occurrence.
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var availability: CalendarEvent.Availability
    /// iCalendar RRULE text (FREQ, INTERVAL and BYDAY are understood); nil for a single event.
    public var recurrence: String?
    /// The series this occurrence belongs to, for occurrences copied from Calendar; defaults to `id`.
    public var seriesID: String?
    /// True for an occurrence copied from a repeating Calendar series.
    public var repeats: Bool?
    public var location: String?
    /// Calendar's travel time, in minutes.
    public var travelMinutes: Int?
    public var isCancelled: Bool
    public var isDeclined: Bool

    public init(
      id: String, calendarID: String, title: String, start: Date, end: Date,
      isAllDay: Bool = false, availability: CalendarEvent.Availability = .busy,
      recurrence: String? = nil, seriesID: String? = nil, repeats: Bool? = nil,
      location: String? = nil, travelMinutes: Int? = nil, isCancelled: Bool = false,
      isDeclined: Bool = false
    ) {
      self.id = id
      self.calendarID = calendarID
      self.title = title
      self.start = start
      self.end = end
      self.isAllDay = isAllDay
      self.availability = availability
      self.recurrence = recurrence
      self.seriesID = seriesID
      self.repeats = repeats
      self.location = location
      self.travelMinutes = travelMinutes
      self.isCancelled = isCancelled
      self.isDeclined = isDeclined
    }
  }

  public var lists: [ReminderListInfo]
  public var calendars: [ReminderListInfo]
  public var reminders: [Reminder]
  public var events: [Event]

  public init(
    lists: [ReminderListInfo], calendars: [ReminderListInfo], reminders: [Reminder],
    events: [Event]
  ) {
    self.lists = lists
    self.calendars = calendars
    self.reminders = reminders
    self.events = events
  }
}

/// A `RemindersBridge` over `FakeData` in a JSON file, so development builds never read or write
/// the owner's Reminders and Calendar. Every write is saved to the file at once.
public final class FakeBridge: RemindersBridge, @unchecked Sendable {
  public enum FakeError: Error, Equatable {
    case listNotFound(String)
    case reminderNotFound(String)
    case listNotEmpty(String)
  }

  public static let didChange = Notification.Name("FakeBridge.didChange")
  public let fileURL: URL
  public let calendar: Calendar
  /// The time used for completion and creation dates.
  public let clock: @Sendable () -> Date
  private var data: FakeData
  private let lock = NSLock()

  /// Opens `fileURL`, creating it from the sample data set when it does not exist.
  public init(
    fileURL: URL, calendar: Calendar = .current, clock: @escaping @Sendable () -> Date = { Date() }
  ) throws {
    self.fileURL = fileURL
    self.calendar = calendar
    self.clock = clock
    let now = clock()
    if FileManager.default.fileExists(atPath: fileURL.path) {
      data = try Self.decoder.decode(FakeData.self, from: Data(contentsOf: fileURL))
    } else {
      data = .sample(now: now, calendar: calendar)
      try FileManager.default.createDirectory(
        at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Self.encoder.encode(data).write(to: fileURL, options: .atomic)
    }
  }

  public var current: FakeData { locked { data } }

  /// Replaces the whole data set, such as with the sample or a copy of the real data.
  public func replace(with newData: FakeData) throws {
    try mutate { $0 = newData }
  }

  // MARK: Access

  public var hasRemindersAccess: Bool { true }
  public var hasCalendarAccess: Bool { true }
  public func requestAccess() async throws {}
  public func refreshSourcesIfNecessary() {}

  public func observeChanges(_ onChange: @escaping @Sendable () -> Void) -> any NSObjectProtocol {
    NotificationCenter.default.addObserver(forName: Self.didChange, object: self, queue: nil) {
      _ in onChange()
    }
  }

  // MARK: Reading

  public func reminderLists() -> [ReminderListInfo] { locked { data.lists } }
  public func calendars() -> [ReminderListInfo] { locked { data.calendars } }

  public func reminderEntries(listIDs: Set<String>?) async -> [ReminderEntry] {
    let reminders = locked { data.reminders }
    return reminders.filter { listIDs?.contains($0.listID) ?? true }.map {
      ReminderEntry(
        id: $0.id, listID: $0.listID, title: $0.title, notes: $0.notes,
        isCompleted: $0.isCompleted, completionDate: $0.completionDate,
        due: ComponentsCoding.due(ComponentsCoding.components($0.due), calendar: calendar))
    }
  }

  public func events(in interval: DateInterval, calendarIDs: Set<String>?) -> [CalendarEvent] {
    locked { data.events }
      .filter { calendarIDs?.contains($0.calendarID) ?? true }
      .flatMap { occurrences(of: $0, in: interval) }
      .sorted { $0.start < $1.start }
  }

  func occurrences(of event: FakeData.Event, in interval: DateInterval) -> [CalendarEvent] {
    let duration = event.end.timeIntervalSince(event.start)
    let days = event.isAllDay ? max(1, Int((duration / 86400).rounded())) : 0
    func occurrence(_ start: Date) -> CalendarEvent? {
      let end =
        event.isAllDay
        ? calendar.date(byAdding: .day, value: days, to: start)!
        : start.addingTimeInterval(duration)
      guard start < interval.end, end > interval.start else { return nil }
      return CalendarEvent(
        key: OccurrenceKey(externalIdentifier: event.seriesID ?? event.id, occurrenceDate: start),
        title: event.title, calendarID: event.calendarID, start: start, end: end,
        isAllDay: event.isAllDay, availability: event.availability,
        isCancelled: event.isCancelled, isDeclined: event.isDeclined,
        travelMinutes: event.travelMinutes,
        isRecurring: event.recurrence != nil || event.repeats == true)
    }
    guard let rule = event.recurrence.flatMap(RecurrenceRule.init) else {
      return occurrence(event.start).map { [$0] } ?? []
    }
    let firstDay = calendar.startOfDay(for: event.start)
    let time = calendar.dateComponents([.hour, .minute], from: event.start)
    // Occurrences that started before the interval can still overlap it.
    let earliest = calendar.date(
      byAdding: .day, value: -(days + 1),
      to: calendar.startOfDay(for: interval.start.addingTimeInterval(-duration)))!
    var day = max(firstDay, earliest)
    var result: [CalendarEvent] = []
    while day < interval.end {
      if rule.matches(day, first: firstDay, calendar: calendar) {
        let start =
          event.isAllDay
          ? day
          : calendar.date(
            bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: day)!
        if let occurrence = occurrence(start) { result.append(occurrence) }
      }
      day = calendar.date(byAdding: .day, value: 1, to: day)!
    }
    return result
  }

  // MARK: Writing reminders

  public func createReminder(title: String, notes: String, listID: String) throws -> String {
    let id = Self.newID()
    try mutate { data in
      guard data.lists.contains(where: { $0.id == listID }) else {
        throw FakeError.listNotFound(listID)
      }
      data.reminders.append(
        .init(id: id, listID: listID, title: title, notes: notes, creationDate: clock()))
    }
    return id
  }

  public func updateReminder(id: String, title: String?, notes: String?, listID: String?) throws {
    try mutate { data in
      let index = try Self.index(of: id, in: data)
      if let listID {
        guard data.lists.contains(where: { $0.id == listID }) else {
          throw FakeError.listNotFound(listID)
        }
        data.reminders[index].listID = listID
      }
      if let title { data.reminders[index].title = title }
      if let notes { data.reminders[index].notes = notes }
    }
  }

  /// Completing a repeating reminder moves it to its next due date and keeps a completed copy,
  /// close to what Reminders does.
  public func setCompleted(id: String, _ completed: Bool) throws {
    let now = clock()
    try mutate { data in
      let index = try Self.index(of: id, in: data)
      var reminder = data.reminders[index]
      if completed, !reminder.isCompleted,
        let rule = reminder.recurrence.flatMap(RecurrenceRule.init),
        let components = ComponentsCoding.components(reminder.due),
        let due = calendar.date(from: components)
      {
        var done = reminder
        done.id = Self.newID()
        done.recurrence = nil
        done.isCompleted = true
        done.completionDate = now
        data.reminders.append(done)
        let next = rule.next(after: max(due, now), from: due, calendar: calendar)
        reminder.due = ComponentsCoding.dictionary(
          calendar.dateComponents(
            components.hour == nil
              ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute],
            from: next))
      } else {
        reminder.isCompleted = completed
        reminder.completionDate = completed ? now : nil
      }
      data.reminders[index] = reminder
    }
  }

  public func stopRepeating(id: String) throws {
    try mutate { data in data.reminders[try Self.index(of: id, in: data)].recurrence = nil }
  }

  public func isRepeating(id: String) -> Bool {
    locked { data.reminders.first { $0.id == id }?.recurrence != nil }
  }

  public func createList(title: String) throws -> String {
    let id = Self.newID()
    try mutate { $0.lists.append(ReminderListInfo(id: id, title: title, source: "Fake")) }
    return id
  }

  public func removeEmptyList(id: String) async throws {
    try mutate { data in
      guard data.lists.contains(where: { $0.id == id }) else { throw FakeError.listNotFound(id) }
      guard !data.reminders.contains(where: { $0.listID == id }) else {
        throw FakeError.listNotEmpty(id)
      }
      data.lists.removeAll { $0.id == id }
    }
  }

  public func createRecurringReminder(
    title: String, listID: String, weekdays: Set<Int>, minute: Int, now: Date
  ) throws {
    try mutate { data in
      guard data.lists.contains(where: { $0.id == listID }) else {
        throw FakeError.listNotFound(listID)
      }
      guard
        !data.reminders.contains(where: {
          $0.listID == listID && $0.title == title && !$0.isCompleted
        }), !weekdays.isEmpty
      else { return }
      let first = firstOccurrence(
        weekdays: weekdays, minute: minute, after: now, calendar: calendar)
      let days = weekdays.sorted().map { RecurrenceRule.dayCodes[$0 - 1] }.joined(separator: ",")
      data.reminders.append(
        .init(
          id: Self.newID(), listID: listID, title: title,
          due: ComponentsCoding.dictionary(
            calendar.dateComponents([.year, .month, .day, .hour, .minute], from: first)),
          recurrence: "FREQ=WEEKLY;BYDAY=\(days)", creationDate: now))
    }
  }

  // MARK: Snapshot and restore

  public func snapshot(reason: String, at now: Date) async -> ReminderSnapshot {
    let data = current
    return ReminderSnapshot(
      takenAt: now, reason: reason,
      lists: data.lists.map { list in
        ReminderSnapshot.List(
          identifier: list.id, title: list.title,
          reminders: data.reminders.filter { $0.listID == list.id }.map {
            ReminderSnapshot.Reminder(
              identifier: $0.id, title: $0.title, notes: $0.notes.isEmpty ? nil : $0.notes,
              isCompleted: $0.isCompleted, completionDate: $0.completionDate,
              dueDateComponents: $0.due, recurrenceRules: $0.recurrence.map { [$0] } ?? [],
              creationDate: $0.creationDate)
          })
      })
  }

  public func restoreMissing(from snapshot: ReminderSnapshot) throws -> ReminderRestoreResult {
    var result = ReminderRestoreResult()
    try mutate { data in
      for list in snapshot.lists {
        let missing = list.reminders.filter { saved in
          !data.reminders.contains { $0.id == saved.identifier }
        }
        guard !missing.isEmpty else { continue }
        let target: ReminderListInfo
        if let existing = data.lists.first(where: { $0.id == list.identifier })
          ?? data.lists.first(where: { $0.title == list.title })
          ?? data.lists.first(where: { $0.title == "\(list.title) (restored)" })
        {
          target = existing
        } else {
          target = ReminderListInfo(
            id: Self.newID(), title: "\(list.title) (restored)", source: "Fake")
          data.lists.append(target)
          result.listsCreated.append(target.title)
        }
        // As in EventKitBridge: skip a reminder restored earlier (same title and notes in the list).
        var copies = data.reminders.filter { $0.listID == target.id }.map {
          "\($0.title)\u{0}\($0.notes)"
        }
        for saved in missing {
          if let index = copies.firstIndex(of: "\(saved.title)\u{0}\(saved.notes ?? "")") {
            copies.remove(at: index)
            continue
          }
          let id = Self.newID()
          data.reminders.append(
            .init(
              id: id, listID: target.id, title: saved.title, notes: saved.notes ?? "",
              isCompleted: saved.isCompleted, completionDate: saved.completionDate,
              due: saved.dueDateComponents, creationDate: saved.creationDate))
          if !saved.recurrenceRules.isEmpty { result.recurrenceDropped.append(saved.title) }
          result.mapping[saved.identifier] = id
          result.restored.append(.init(title: saved.title, list: target.title))
        }
      }
    }
    return result
  }

  // MARK: Storage

  private static let encoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    return encoder
  }()

  private static let decoder: JSONDecoder = {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }()

  private static func newID() -> String { "fake-\(UUID().uuidString)" }

  private static func index(of id: String, in data: FakeData) throws -> Int {
    guard let index = data.reminders.firstIndex(where: { $0.id == id }) else {
      throw FakeError.reminderNotFound(id)
    }
    return index
  }

  private func locked<T>(_ body: () throws -> T) rethrows -> T {
    lock.lock()
    defer { lock.unlock() }
    return try body()
  }

  /// Applies `change`, saves the file, then posts `didChange`. Nothing changes when either throws.
  private func mutate(_ change: (inout FakeData) throws -> Void) throws {
    try locked {
      var copy = data
      try change(&copy)
      try Self.encoder.encode(copy).write(to: fileURL, options: .atomic)
      data = copy
    }
    NotificationCenter.default.post(name: Self.didChange, object: self)
  }
}

/// The part of an iCalendar RRULE the fake data uses: FREQ, INTERVAL and BYDAY.
struct RecurrenceRule {
  enum Frequency: String {
    case daily = "DAILY"
    case weekly = "WEEKLY"
    case monthly = "MONTHLY"
    case yearly = "YEARLY"
  }

  static let dayCodes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]

  var frequency: Frequency
  var interval = 1
  /// 1 = Sunday; empty means the weekday of the first occurrence.
  var weekdays: Set<Int> = []

  init?(_ text: String) {
    var fields: [String: String] = [:]
    for part in text.split(separator: ";") {
      let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
      if pair.count == 2 { fields[pair[0].uppercased()] = pair[1] }
    }
    guard let frequency = fields["FREQ"].flatMap({ Frequency(rawValue: $0.uppercased()) }) else {
      return nil
    }
    self.frequency = frequency
    interval = max(1, fields["INTERVAL"].flatMap(Int.init) ?? 1)
    // "2MO" (second Monday) is read as every Monday; good enough for fake data.
    for code in fields["BYDAY"]?.split(separator: ",") ?? [] {
      if let index = Self.dayCodes.firstIndex(of: String(code.suffix(2)).uppercased()) {
        weekdays.insert(index + 1)
      }
    }
  }

  /// Whether `day` (a start of day on or after `first`) has an occurrence.
  func matches(_ day: Date, first: Date, calendar: Calendar) -> Bool {
    switch frequency {
    case .daily:
      return calendar.dateComponents([.day], from: first, to: day).day! % interval == 0
    case .weekly:
      let days = weekdays.isEmpty ? [calendar.component(.weekday, from: first)] : weekdays
      guard days.contains(calendar.component(.weekday, from: day)) else { return false }
      let weekStart = calendar.dateInterval(of: .weekOfYear, for: first)!.start
      let weeks = calendar.dateComponents([.day], from: weekStart, to: day).day! / 7
      return weeks % interval == 0
    case .monthly:
      guard calendar.component(.day, from: day) == calendar.component(.day, from: first) else {
        return false
      }
      return calendar.dateComponents([.month], from: first, to: day).month! % interval == 0
    case .yearly:
      let a = calendar.dateComponents([.month, .day], from: first)
      let b = calendar.dateComponents([.month, .day], from: day)
      guard a.month == b.month, a.day == b.day else { return false }
      return calendar.dateComponents([.year], from: first, to: day).year! % interval == 0
    }
  }

  /// The first occurrence after `date` of a series whose first occurrence is `first`,
  /// at the same time of day as `first`.
  func next(after date: Date, from first: Date, calendar: Calendar) -> Date {
    let firstDay = calendar.startOfDay(for: first)
    let time = calendar.dateComponents([.hour, .minute], from: first)
    var day = calendar.startOfDay(for: date)
    for _ in 0..<(400 * interval) {
      let candidate = calendar.date(
        bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: day)!
      if candidate > date, matches(day, first: firstDay, calendar: calendar) { return candidate }
      day = calendar.date(byAdding: .day, value: 1, to: day)!
    }
    return date
  }
}
