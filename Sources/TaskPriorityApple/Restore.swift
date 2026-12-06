#if canImport(EventKit)
  import EventKit
  import Foundation
  import TaskPriorityStore

  extension EventKitBridge {
    public struct RestoreResult: Sendable {
      /// Old identifier → identifier of the recreated reminder.
      public var mapping: [String: String]
      /// Reminders recreated without their repeat rule (EventKit cannot parse RRULE text).
      public var recurrenceDropped: [String]
      public var listsCreated: [String]
    }

    /// Recreates every reminder in `snapshot` that no longer exists, in its original list when that
    /// list still exists (by identifier, then by title), else in a new "<title> (restored)" list.
    /// Existing reminders are never touched. Restored reminders get new identifiers; pass the
    /// mapping to `Store.remapReminderIDs` (M0 spike 6). Repeat rules are not restored.
    public func restoreMissing(from snapshot: ReminderSnapshot) throws -> RestoreResult {
      var result = RestoreResult(mapping: [:], recurrenceDropped: [], listsCreated: [])
      let lists = store.calendars(for: .reminder)
      for list in snapshot.lists {
        let missing = list.reminders.filter {
          store.calendarItem(withIdentifier: $0.identifier) == nil
        }
        guard !missing.isEmpty else { continue }
        let target: EKCalendar
        if let existing = lists.first(where: { $0.calendarIdentifier == list.identifier })
          ?? lists.first(where: { $0.title == list.title })
        {
          target = existing
        } else {
          let id = try createList(title: "\(list.title) (restored)")
          target = store.calendar(withIdentifier: id)!
          result.listsCreated.append(target.title)
        }
        for saved in missing {
          let reminder = EKReminder(eventStore: store)
          reminder.calendar = target
          reminder.title = saved.title
          reminder.notes = saved.notes
          reminder.url = saved.url.flatMap(URL.init(string:))
          reminder.priority = saved.priority
          reminder.startDateComponents = Self.dateComponents(saved.startDateComponents)
          reminder.dueDateComponents = Self.dateComponents(saved.dueDateComponents)
          for date in saved.alarmDates { reminder.addAlarm(EKAlarm(absoluteDate: date)) }
          for offset in saved.alarmOffsets { reminder.addAlarm(EKAlarm(relativeOffset: offset)) }
          reminder.isCompleted = saved.isCompleted
          if saved.isCompleted { reminder.completionDate = saved.completionDate }
          if !saved.recurrenceRules.isEmpty { result.recurrenceDropped.append(saved.title) }
          try store.save(reminder, commit: false)
          result.mapping[saved.identifier] = reminder.calendarItemIdentifier
        }
      }
      try store.commit()
      return result
    }

    static func dateComponents(_ values: [String: Int]?) -> DateComponents? {
      guard let values else { return nil }
      var components = DateComponents(
        year: values["year"], month: values["month"], day: values["day"], hour: values["hour"],
        minute: values["minute"], second: values["second"])
      if let offset = values["secondsFromGMT"] {
        components.timeZone = TimeZone(secondsFromGMT: offset)
      }
      return components
    }
  }
#endif
