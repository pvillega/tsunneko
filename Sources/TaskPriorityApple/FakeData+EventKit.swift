#if canImport(EventKit)
  import EventKit
  import Foundation
  import TaskPriorityCore

  extension FakeData {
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
      let store = EKEventStore()
      guard try await store.requestFullAccessToReminders(),
        try await store.requestFullAccessToEvents()
      else { throw CopyError.accessDenied }

      let lists = store.calendars(for: .reminder)
      let reminders: [EKReminder] =
        lists.isEmpty
        ? []
        : await withCheckedContinuation { continuation in
          store.fetchReminders(matching: store.predicateForReminders(in: lists)) { reminders in
            nonisolated(unsafe) let reminders = reminders ?? []
            continuation.resume(returning: reminders)
          }
        }
      let completedSince = now.addingTimeInterval(-30 * 86400)

      let calendars = store.calendars(for: .event)
      let events =
        calendars.isEmpty
        ? []
        : store.events(
          matching: store.predicateForEvents(
            withStart: now.addingTimeInterval(-30 * 86400),
            end: now.addingTimeInterval(90 * 86400), calendars: calendars))

      return FakeData(
        lists: lists.map {
          ReminderListInfo(id: $0.calendarIdentifier, title: $0.title, source: $0.source.title)
        },
        calendars: calendars.map {
          ReminderListInfo(id: $0.calendarIdentifier, title: $0.title, source: $0.source.title)
        },
        reminders:
          reminders
          .filter { !$0.isCompleted || ($0.completionDate ?? .distantPast) > completedSince }
          .map { reminder in
            let saved = EventKitBridge.snapshotReminder(reminder)
            return Reminder(
              id: saved.identifier, listID: reminder.calendar.calendarIdentifier,
              title: saved.title, notes: saved.notes ?? "", isCompleted: saved.isCompleted,
              completionDate: saved.completionDate, due: saved.dueDateComponents,
              recurrence: saved.recurrenceRules.first, creationDate: saved.creationDate)
          },
        events: events.map { event in
          let copy = EventKitBridge.calendarEvent(event)
          return Event(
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
