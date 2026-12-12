#if canImport(EventKit)
  import EventKit
  import Foundation
  import TaskPriorityCore

  extension EventKitBridge {
    public enum CopyError: Error, CustomStringConvertible {
      case accessDenied
      public var description: String {
        "Reminders and Calendar access is needed to copy the real data."
      }
    }

    /// A copy of the Reminders and Calendar data on this Mac, to seed the fake data set.
    ///
    /// Read-only: this uses its own `EKEventStore` and only reads it. It never saves, removes or
    /// commits anything, so the real data stays as it is. It copies every reminder list, open
    /// reminders and those completed in the last 30 days, every calendar, and event occurrences
    /// from 30 days back to 90 days ahead (repeating series become single occurrences).
    public static func copyOfRealData(now: Date = Date()) async throws -> FakeData {
      let source = EventKitBridge()
      guard try await source.store.requestFullAccessToReminders(),
        try await source.store.requestFullAccessToEvents()
      else { throw CopyError.accessDenied }

      let reminders = await source.fetchReminders()
      let completedSince = now.addingTimeInterval(-30 * 86400)
      let events = source.ekEvents(
        in: DateInterval(start: completedSince, end: now.addingTimeInterval(90 * 86400)))

      return FakeData(
        lists: source.reminderLists(), calendars: source.calendars(),
        reminders:
          reminders
          .filter { !$0.isCompleted || ($0.completionDate ?? .distantPast) > completedSince }
          .map { reminder in
            let saved = EventKitBridge.snapshotReminder(reminder)
            return FakeData.Reminder(
              id: saved.identifier, listID: reminder.calendar.calendarIdentifier,
              title: saved.title, notes: saved.notes ?? "", isCompleted: saved.isCompleted,
              completionDate: saved.completionDate, due: saved.dueDateComponents,
              recurrence: saved.recurrenceRules.first, creationDate: saved.creationDate)
          },
        events: events.map { event in
          let copy = EventKitBridge.calendarEvent(event)
          return FakeData.Event(
            id: "\(copy.key.seriesID)@\(Int(copy.key.occurrenceDate.timeIntervalSince1970))",
            calendarID: copy.calendarID, title: copy.title, start: copy.start, end: copy.end,
            isAllDay: copy.isAllDay, availability: copy.availability,
            seriesID: copy.key.seriesID, repeats: copy.isRecurring ? true : nil,
            location: event.location, travelMinutes: copy.travelMinutes,
            isCancelled: copy.isCancelled, isDeclined: copy.isDeclined)
        })
    }
  }
#endif
