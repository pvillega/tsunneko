#if canImport(EventKit)
  import EventKit
  import Foundation
  import TaskPriorityStore

  extension EventKitBridge {
    public struct RestoreResult: Sendable {
      public struct Restored: Sendable, Hashable {
        public var title: String
        /// The list it was recreated in.
        public var list: String
      }
      /// Old identifier → identifier of the recreated reminder.
      public var mapping: [String: String]
      /// Every recreated reminder, in snapshot order, for the summary shown after a restore.
      public var restored: [Restored]
      /// Reminders recreated without their repeat rule (EventKit cannot parse RRULE text).
      public var recurrenceDropped: [String]
      public var listsCreated: [String]
    }

    /// Recreates every reminder in `snapshot` that no longer exists, in its original list when that
    /// list still exists (by identifier, then by title), else in a new "<title> (restored)" list.
    /// Existing reminders are never touched. Restored reminders get new identifiers; pass the
    /// mapping to `Store.remapReminderIDs` (M0 spike 6). Repeat rules are not restored.
    public func restoreMissing(from snapshot: ReminderSnapshot) throws -> RestoreResult {
      var result = RestoreResult(
        mapping: [:], restored: [], recurrenceDropped: [], listsCreated: [])
      let lists = store.calendars(for: .reminder)
      for list in snapshot.lists {
        let missing = list.reminders.filter {
          store.calendarItem(withIdentifier: $0.identifier) == nil
        }
        guard !missing.isEmpty else { continue }
        let target: EKCalendar
        if let existing = lists.first(where: { $0.calendarIdentifier == list.identifier })
          ?? lists.first(where: { $0.title == list.title })
          ?? lists.first(where: { $0.title == "\(list.title) (restored)" })
        {
          target = existing
        } else {
          let id = try createList(title: "\(list.title) (restored)")
          target = store.calendar(withIdentifier: id)!
          result.listsCreated.append(target.title)
        }
        // The snapshot keeps the deleted reminder's old identifier, so a reminder restored earlier
        // still looks missing. Skip it when a reminder with the same title and notes is in the list.
        var copies = fetchSync(in: target).map { Self.restoreKey($0.title, $0.notes) }
        for saved in missing {
          if let index = copies.firstIndex(of: Self.restoreKey(saved.title, saved.notes)) {
            copies.remove(at: index)
            continue
          }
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
          result.restored.append(.init(title: saved.title, list: target.title))
        }
      }
      try store.commit()
      return result
    }

    static func restoreKey(_ title: String?, _ notes: String?) -> String {
      "\(title ?? "")\u{0}\(notes ?? "")"
    }

    private func fetchSync(in list: EKCalendar) -> [EKReminder] {
      let semaphore = DispatchSemaphore(value: 0)
      nonisolated(unsafe) var found: [EKReminder] = []
      store.fetchReminders(matching: store.predicateForReminders(in: [list])) { reminders in
        found = reminders ?? []
        semaphore.signal()
      }
      semaphore.wait()
      return found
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
