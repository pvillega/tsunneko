import Foundation
import PropertyBased
import TaskPriorityCore
import Testing

/// A generated moment and the events around it. Described from its raw fields, never from what
/// the code under test computes from them.
struct NowDraw: CustomStringConvertible {
  struct Event: CustomStringConvertible {
    /// Minutes from now to leave-by. All-day events use it only for the day (-1, 0 or 1).
    var leaveByIn: Int
    var minutes: Int
    var travel: Int?
    var availability: CalendarEvent.Availability
    var cancelled: Bool
    var declined: Bool
    var allDay: Bool
    var mark: OccurrenceMark?

    var description: String {
      "event(leave-by in \(leaveByIn) min, \(minutes) min, travel \(travel.map { "\($0)" } ?? "none"), "
        + "\(availability), cancelled \(cancelled), declined \(declined), all-day \(allDay), "
        + "mark \(mark.map { "\($0)" } ?? "none"))"
    }
  }

  /// A normal week and the weeks of both 2026 daylight-saving changes in Europe (29 Mar, 25 Oct)
  /// and the US (8 Mar, 1 Nov).
  static let weeks = [
    DateComponents(year: 2026, month: 12, day: 7), DateComponents(year: 2026, month: 3, day: 23),
    DateComponents(year: 2026, month: 10, day: 19), DateComponents(year: 2026, month: 3, day: 2),
    DateComponents(year: 2026, month: 10, day: 26),
  ]
  static let zones = ["UTC", "Europe/Madrid", "America/New_York"]

  var week: Int
  var zone: Int
  /// Minutes after Monday 00:00 of the week, local time.
  var minute: Int
  var tasks: Int
  var events: [Event]

  var description: String {
    "\(Self.zones[zone]), week of \(Self.weeks[week].month!)/\(Self.weeks[week].day!), "
      + "Monday + \(minute) min, \(tasks) tasks, \(events)"
  }

  var context: EngineContext {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: Self.zones[zone])!
    calendar.firstWeekday = 2
    let now = calendar.date(
      byAdding: .minute, value: minute, to: calendar.date(from: Self.weeks[week])!)!
    let work = Area(name: "Work", kind: .work, weeklyHours: 40)
    let home = Area(name: "Home", kind: .personal, weeklyHours: 10)
    let tasks = (0..<tasks).map { index in
      TaskItem(
        title: "Task \(index)", areaID: index.isMultiple(of: 2) ? work.id : home.id,
        createdAt: now.addingTimeInterval(-86_400))
    }
    var marks: [OccurrenceKey: OccurrenceMark] = [:]
    let events = self.events.enumerated().map { index, draw in
      let start: Date
      let end: Date
      if draw.allDay {
        start = calendar.date(
          byAdding: .day, value: draw.leaveByIn, to: calendar.startOfDay(for: now))!
        end = calendar.date(byAdding: .day, value: 1, to: start)!
      } else {
        start = now.addingTimeInterval(Double(draw.leaveByIn + (draw.travel ?? 0)) * 60)
        end = start.addingTimeInterval(Double(draw.minutes) * 60)
      }
      let key = OccurrenceKey(externalIdentifier: "E\(index)", occurrenceDate: start)
      marks[key] = draw.mark
      return CalendarEvent(
        key: key, title: "Event \(index)", calendarID: "cal", start: start, end: end,
        isAllDay: draw.allDay, availability: draw.availability, isCancelled: draw.cancelled,
        isDeclined: draw.declined, travelMinutes: draw.travel)
    }
    return EngineContext(
      now: now, calendar: calendar,
      workHours: [.weekly(weekdays: [2, 3, 4, 5, 6], startMinute: 9 * 60, endMinute: 17 * 60)],
      areas: [work, home], tasks: tasks, events: events, marks: marks)
  }
}

let nowEventGen = zip(
  // Most leave-by times sit within a few minutes of now, so both sides of the boundary come up.
  Gen<Int>.oneOf(Gen.int(in: -2...2), Gen.int(in: -15...15), Gen.int(in: -300...300)),
  Gen.int(in: 1...180), Gen.int(in: 1...60).optional(valueRate: 0.4),
  oneOf([CalendarEvent.Availability.busy, .busy, .busy, .free, .tentative, .unavailable]),
  Gen.bool(0.1), Gen.bool(0.1), Gen.bool(0.1),
  oneOf([nil, nil, nil, nil, OccurrenceMark.done, .skipped])
).map { leaveByIn, minutes, travel, availability, cancelled, declined, allDay, mark in
  NowDraw.Event(
    leaveByIn: allDay ? leaveByIn.signum() : leaveByIn, minutes: minutes, travel: travel,
    availability: availability, cancelled: cancelled, declined: declined, allDay: allDay,
    mark: mark)
}

let nowGen = zip(
  Gen.int(in: NowDraw.weeks.indices), Gen.int(in: 0...2), Gen.int(in: 0...(7 * 24 * 60 - 1)),
  Gen.int(in: 0...2),
  nowEventGen.array(of: 0...3)
).map { NowDraw(week: $0, zone: $1, minute: $2, tasks: $3, events: $4) }

@Suite struct NowInvariants {
  @Test(
    "NOW-2 · C3, Q7 as changed 10 Dec 2026: a commitment takes over from leave-by until it ends")
  func takeoverRunsFromLeaveByToEnd() async {
    let reach = Reach()
    await checkRule(count: 1000, input: nowGen) { draw in
      let context = draw.context
      let now = context.now
      let inWindow = context.events.filter { Requirement.leaveBy($0) <= now && now < $0.end }
      let due = inWindow.filter { Requirement.takesOver($0, marks: context.marks) }
      let decision = context.nowView().decision
      if case .commitment(.event(let event)) = decision {
        #expect(due.contains(event), "NOW-2 · Q7: \(event.title) took over outside leave-by to end")
      } else {
        #expect(
          due.isEmpty, "NOW-2 · C3: \(due.map(\.title)) should take over, Now shows \(decision)")
      }
      var states: Set<String> = []
      if !due.isEmpty { states.insert("takeover") }
      if due.contains(where: { ($0.travelMinutes ?? 0) > 0 && now < $0.start }) {
        states.insert("travel before start")
      }
      if inWindow.count > due.count { states.insert("excluded event in its window") }
      let soon = context.events.filter {
        Requirement.takesOver($0, marks: context.marks)
          && (now..<now.addingTimeInterval(600)).contains(Requirement.leaveBy($0))
      }
      if !soon.isEmpty { states.insert("10 min before leave-by") }
      reach.record(states)
    }
    for shortfall in reach.shortfalls(
      after: 1000,
      [
        "takeover": 0.15, "travel before start": 0.05, "excluded event in its window": 0.15,
        "10 min before leave-by": 0.1,
      ])
    {
      Issue.record("NOW-2 inputs: \(shortfall)")
    }
  }
}
