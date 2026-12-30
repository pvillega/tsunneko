#if canImport(EventKit)
  import EventKit
  import Foundation
  import TaskPriorityCore
  import TaskPriorityStore

  /// The only code that talks to EventKit. Reminders are read and written; Calendar is only read (C19).
  ///
  /// There is deliberately no method that saves or removes an event, and no method that removes a
  /// reminder: dropping completes it (Q4).
  public final class EventKitBridge: @unchecked Sendable {
    let store = EKEventStore()

    /// Calendar's own Travel Time for an event, or nil. Reads nothing until
    /// `TravelTime.install()` runs, so the Mac App Store build, which never calls it, ships
    /// without the private property read.
    nonisolated(unsafe) static var calendarTravelMinutes: (EKEvent) -> Int? = { _ in nil }

    public init() {}

    public var hasRemindersAccess: Bool {
      EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }

    public var hasCalendarAccess: Bool {
      EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    public func requestAccess() async throws {
      _ = try await store.requestFullAccessToReminders()
      _ = try await store.requestFullAccessToEvents()
    }

    // MARK: Reading

    public typealias ListInfo = ReminderListInfo

    public func reminderLists() -> [ListInfo] {
      store.calendars(for: .reminder).map {
        ListInfo(id: $0.calendarIdentifier, title: $0.title, source: $0.source.title)
      }
    }

    public func calendars() -> [ListInfo] {
      store.calendars(for: .event).map {
        ListInfo(id: $0.calendarIdentifier, title: $0.title, source: $0.source.title)
      }
    }

    /// Every reminder in `listIDs` (all lists when nil), open and completed.
    func fetchReminders(listIDs: Set<String>? = nil) async -> [EKReminder] {
      let lists = store.calendars(for: .reminder).filter {
        listIDs?.contains($0.calendarIdentifier) ?? true
      }
      guard !lists.isEmpty else { return [] }
      let predicate = store.predicateForReminders(in: lists)
      return await withCheckedContinuation { continuation in
        store.fetchReminders(matching: predicate) { reminders in
          nonisolated(unsafe) let reminders = reminders ?? []
          continuation.resume(returning: reminders)
        }
      }
    }

    public func reminderEntries(listIDs: Set<String>?) async -> [ReminderEntry] {
      await fetchReminders(listIDs: listIDs).map(Self.entry)
    }

    static func entry(_ reminder: EKReminder) -> ReminderEntry {
      ReminderEntry(
        id: reminder.calendarItemIdentifier, listID: reminder.calendar.calendarIdentifier,
        title: reminder.title ?? "", notes: reminder.notes ?? "",
        isCompleted: reminder.isCompleted, completionDate: reminder.completionDate,
        due: due(reminder.dueDateComponents))
    }

    static func due(_ components: DateComponents?) -> ReminderEntry.Due? {
      ComponentsCoding.due(components)
    }

    func ekEvents(in interval: DateInterval, calendarIDs: Set<String>? = nil) -> [EKEvent] {
      let calendars = store.calendars(for: .event).filter {
        calendarIDs?.contains($0.calendarIdentifier) ?? true
      }
      guard !calendars.isEmpty else { return [] }
      let predicate = store.predicateForEvents(
        withStart: interval.start, end: interval.end, calendars: calendars)
      return store.events(matching: predicate)
    }

    public func events(in interval: DateInterval, calendarIDs: Set<String>?) -> [CalendarEvent] {
      ekEvents(in: interval, calendarIDs: calendarIDs).map(Self.calendarEvent)
    }

    public func travelDestinations(in interval: DateInterval) -> [TravelDestination] {
      ekEvents(in: interval).compactMap { event in
        guard !event.isAllDay, event.startDate > interval.start, event.startDate < interval.end,
          Self.calendarTravelMinutes(event) == nil,
          let coordinate = event.structuredLocation?.geoLocation?.coordinate
        else { return nil }
        return TravelDestination(
          key: Self.occurrenceKey(event), arrival: event.startDate,
          latitude: coordinate.latitude, longitude: coordinate.longitude)
      }
    }

    static func occurrenceKey(_ event: EKEvent) -> OccurrenceKey {
      OccurrenceKey(
        externalIdentifier: event.calendarItemExternalIdentifier ?? event.calendarItemIdentifier,
        occurrenceDate: event.occurrenceDate ?? event.startDate)
    }

    static func calendarEvent(_ event: EKEvent) -> CalendarEvent {
      let availability: CalendarEvent.Availability =
        switch event.availability {
        case .free: .free
        case .tentative: .tentative
        case .unavailable: .unavailable
        case .busy: .busy
        // Calendars without availability (Birthdays, most subscriptions): a timed event still
        // counts as busy, but an all-day one must not become a day off.
        default: event.isAllDay ? .free : .busy
        }
      let declined =
        event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined }
        ?? false
      return CalendarEvent(
        key: occurrenceKey(event),
        title: event.title ?? "", calendarID: event.calendar.calendarIdentifier,
        start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
        availability: availability, isCancelled: event.status == .canceled,
        isDeclined: declined, travelMinutes: calendarTravelMinutes(event),
        isRecurring: event.hasRecurrenceRules)
    }

    // MARK: Writing reminders

    public enum BridgeError: Error, Equatable {
      case listNotFound(String)
      case reminderNotFound(String)
      case listNotEmpty(String)
    }

    private func list(_ id: String) throws -> EKCalendar {
      guard let list = store.calendar(withIdentifier: id),
        list.allowedEntityTypes.contains(.reminder)
      else { throw BridgeError.listNotFound(id) }
      return list
    }

    private func reminder(_ id: String) throws -> EKReminder {
      guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
        throw BridgeError.reminderNotFound(id)
      }
      return reminder
    }

    /// Creates a reminder and returns its identifier.
    public func createReminder(title: String, notes: String = "", listID: String) throws -> String {
      let reminder = EKReminder(eventStore: store)
      reminder.title = title
      reminder.notes = notes.isEmpty ? nil : notes
      reminder.calendar = try list(listID)
      try store.save(reminder, commit: true)
      return reminder.calendarItemIdentifier
    }

    public func updateReminder(
      id: String, title: String? = nil, notes: String? = nil, listID: String? = nil
    ) throws {
      let reminder = try reminder(id)
      if let title { reminder.title = title }
      if let notes { reminder.notes = notes.isEmpty ? nil : notes }
      if let listID { reminder.calendar = try list(listID) }
      try store.save(reminder, commit: true)
    }

    public func setCompleted(id: String, _ completed: Bool) throws {
      let reminder = try reminder(id)
      reminder.isCompleted = completed
      try store.save(reminder, commit: true)
    }

    public func stopRepeating(id: String) throws {
      let reminder = try reminder(id)
      for rule in reminder.recurrenceRules ?? [] { reminder.removeRecurrenceRule(rule) }
      try store.save(reminder, commit: true)
    }

    public func isRepeating(id: String) -> Bool {
      (try? reminder(id))?.hasRecurrenceRules ?? false
    }

    /// Creates a weekly recurring reminder with an alarm at `minute` on `weekdays` (1 = Sunday),
    /// unless an open reminder with that title is already in the list. Used for the Rituals list.
    public func createRecurringReminder(
      title: String, listID: String, weekdays: Set<Int>, minute: Int, now: Date
    ) throws {
      let list = try list(listID)
      let semaphore = DispatchSemaphore(value: 0)
      nonisolated(unsafe) var open: [EKReminder] = []
      store.fetchReminders(
        matching: store.predicateForIncompleteReminders(
          withDueDateStarting: nil, ending: nil, calendars: [list])
      ) { reminders in
        open = reminders ?? []
        semaphore.signal()
      }
      semaphore.wait()
      guard !open.contains(where: { $0.title == title }), !weekdays.isEmpty else { return }

      let calendar = Calendar.current
      let first = firstOccurrence(weekdays: weekdays, minute: minute, after: now)
      let reminder = EKReminder(eventStore: store)
      reminder.title = title
      reminder.calendar = list
      reminder.dueDateComponents = calendar.dateComponents(
        [.year, .month, .day, .hour, .minute], from: first)
      reminder.addAlarm(EKAlarm(relativeOffset: 0))
      reminder.addRecurrenceRule(
        EKRecurrenceRule(
          recurrenceWith: .weekly, interval: 1,
          daysOfTheWeek: weekdays.sorted().compactMap {
            EKWeekday(rawValue: $0).map { EKRecurrenceDayOfWeek($0) }
          },
          daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil,
          setPositions: nil, end: nil))
      try store.save(reminder, commit: true)
    }

    /// Creates a reminder list in the default reminders account.
    public func createList(title: String) throws -> String {
      let list = EKCalendar(for: .reminder, eventStore: store)
      list.title = title
      guard let source = store.defaultCalendarForNewReminders()?.source else {
        throw BridgeError.listNotFound("default")
      }
      list.source = source
      try store.saveCalendar(list, commit: true)
      return list.calendarIdentifier
    }

    public func removeEmptyList(id: String) async throws {
      let list = try list(id)
      guard await fetchReminders(listIDs: [id]).isEmpty else {
        throw BridgeError.listNotEmpty(id)
      }
      try store.removeCalendar(list, commit: true)
    }

    // MARK: Snapshot (C25, Q5)

    public func snapshot(reason: String, at now: Date) async -> ReminderSnapshot {
      let reminders = await fetchReminders()
      let lists = store.calendars(for: .reminder).map { list in
        ReminderSnapshot.List(
          identifier: list.calendarIdentifier, title: list.title,
          reminders: reminders.filter { $0.calendar.calendarIdentifier == list.calendarIdentifier }
            .map(Self.snapshotReminder))
      }
      return ReminderSnapshot(takenAt: now, reason: reason, lists: lists)
    }

    static func components(_ components: DateComponents?) -> [String: Int]? {
      ComponentsCoding.dictionary(components)
    }

    static func snapshotReminder(_ reminder: EKReminder) -> ReminderSnapshot.Reminder {
      let alarms = reminder.alarms ?? []
      return ReminderSnapshot.Reminder(
        identifier: reminder.calendarItemIdentifier,
        externalIdentifier: reminder.calendarItemExternalIdentifier,
        title: reminder.title ?? "", notes: reminder.notes, url: reminder.url?.absoluteString,
        priority: reminder.priority, isCompleted: reminder.isCompleted,
        completionDate: reminder.completionDate,
        startDateComponents: components(reminder.startDateComponents),
        dueDateComponents: components(reminder.dueDateComponents),
        alarmDates: alarms.compactMap(\.absoluteDate),
        alarmOffsets: alarms.filter { $0.absoluteDate == nil }.map(\.relativeOffset),
        recurrenceRules: (reminder.recurrenceRules ?? []).map(recurrenceText),
        creationDate: reminder.creationDate, lastModifiedDate: reminder.lastModifiedDate)
    }

    /// RRULE text built from the rule's parts rather than its undocumented `description`.
    static func recurrenceText(_ rule: EKRecurrenceRule) -> String {
      func ints(_ values: [NSNumber]?) -> [Int] { (values ?? []).map(\.intValue) }
      let frequency: RecurrenceRule.Frequency
      switch rule.frequency {
      case .daily: frequency = .daily
      case .weekly: frequency = .weekly
      case .monthly: frequency = .monthly
      case .yearly: frequency = .yearly
      @unknown default:
        // The description is "EKRecurrenceRule <0x…> RRULE FREQ=…"; keep only the RRULE text.
        let text = rule.description
        return text.range(of: "RRULE ").map { String(text[$0.upperBound...]) } ?? text
      }
      return RecurrenceRule(
        frequency: frequency, interval: rule.interval,
        days: (rule.daysOfTheWeek ?? []).map {
          .init(weekday: $0.dayOfTheWeek.rawValue, week: $0.weekNumber)
        },
        monthDays: ints(rule.daysOfTheMonth), months: ints(rule.monthsOfTheYear),
        weeksOfYear: ints(rule.weeksOfTheYear), yearDays: ints(rule.daysOfTheYear),
        setPositions: ints(rule.setPositions),
        end: rule.recurrenceEnd.map { end in
          end.endDate.map { .until($0) } ?? .count(end.occurrenceCount)
        }
      ).text
    }
  }

  extension EventKitBridge: RemindersBridge {
    public func refreshSourcesIfNecessary() {
      store.refreshSourcesIfNecessary()
    }

    public func observeChanges(_ onChange: @escaping @Sendable () -> Void) -> any NSObjectProtocol {
      NotificationCenter.default.addObserver(
        forName: .EKEventStoreChanged, object: store, queue: nil
      ) { _ in onChange() }
    }
  }
#endif
