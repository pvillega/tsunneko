#if canImport(EventKit)
  import EventKit
  import Foundation
  import TaskPriorityStore

  extension EventKitBridge {
    public typealias RestoreResult = ReminderRestoreResult

    /// Recreates every reminder in `snapshot` that no longer exists, in its original list when that
    /// list still exists (by identifier, then by title), else in a new "<title> (restored)" list.
    /// Existing reminders are never touched. Restored reminders get new identifiers; pass the
    /// mapping to `Store.remapReminderIDs` (M0 spike 6). Repeat rules are rebuilt from their RRULE
    /// text; a reminder whose rule cannot be rebuilt comes back without it, in `recurrenceDropped`.
    public func restoreMissing(from snapshot: ReminderSnapshot) throws -> RestoreResult {
      var result = RestoreResult(
        mapping: [:], restored: [], recurrenceDropped: [], listsCreated: [])
      let lists = store.calendars(for: .reminder)
      // Lists are created first: creating one commits the store, which would also commit the
      // reminders saved so far and keep them if a later step failed.
      var targets: [(target: EKCalendar, missing: [ReminderSnapshot.Reminder])] = []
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
        targets.append((target, missing))
      }
      do {
        for (target, missing) in targets {
          // The snapshot keeps the deleted reminder's old identifier, so a reminder restored
          // earlier still looks missing. Skip it when one with the same title and notes is there.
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
            for offset in saved.alarmOffsets {
              reminder.addAlarm(EKAlarm(relativeOffset: offset))
            }
            reminder.isCompleted = saved.isCompleted
            if saved.isCompleted { reminder.completionDate = saved.completionDate }
            if let rules = saved.restorableRules {
              for rule in rules { reminder.addRecurrenceRule(Self.recurrenceRule(rule)) }
            } else {
              result.recurrenceDropped.append(saved.title)
            }
            try store.save(reminder, commit: false)
            result.mapping[saved.identifier] = reminder.calendarItemIdentifier
            result.restored.append(.init(title: saved.title, list: target.title))
          }
        }
        try store.commit()
      } catch {
        // Drop the uncommitted saves, or the next save elsewhere would commit them unmapped.
        store.reset()
        throw error
      }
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
      ComponentsCoding.components(values)
    }

    /// EventKit has no RRULE initializer, so the rule is built from its parts.
    static func recurrenceRule(_ rule: RecurrenceRule) -> EKRecurrenceRule {
      func numbers(_ values: [Int]) -> [NSNumber]? {
        values.isEmpty ? nil : values.map { NSNumber(value: $0) }
      }
      let frequency: EKRecurrenceFrequency =
        switch rule.frequency {
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        case .yearly: .yearly
        }
      let end: EKRecurrenceEnd? =
        switch rule.end {
        case .count(let count): EKRecurrenceEnd(occurrenceCount: count)
        case .until(let date): EKRecurrenceEnd(end: date)
        case nil: nil
        }
      return EKRecurrenceRule(
        recurrenceWith: frequency, interval: rule.interval,
        daysOfTheWeek: rule.days.isEmpty
          ? nil
          : rule.days.map {
            EKRecurrenceDayOfWeek(
              dayOfTheWeek: EKWeekday(rawValue: $0.weekday)!, weekNumber: $0.week)
          },
        daysOfTheMonth: numbers(rule.monthDays), monthsOfTheYear: numbers(rule.months),
        weeksOfTheYear: numbers(rule.weeksOfYear), daysOfTheYear: numbers(rule.yearDays),
        setPositions: numbers(rule.setPositions), end: end)
    }
  }
#endif
