import Foundation
import PropertyBased
import TaskPriorityCore
import Testing

/// A generated moment with tasks, events and starvation data. Described from its raw fields.
struct PickDraw: CustomStringConvertible {
  struct Task: CustomStringConvertible {
    /// 0 work, 1 home, 2 free time.
    var area: Int
    /// -1 none, 0 Alpha (work), 1 Beta (work), 2 Garden (home, weekends 8:00 to 20:00),
    /// 3 Old (someday).
    var project: Int
    var status: TaskItem.Status
    /// Minutes from now.
    var deferBy: Int?
    var snoozeBy: Int?
    var timeAt: Int?
    var appointment: Bool
    var likely: Int?
    var rank: Int?

    var description: String {
      "task(area \(area), project \(project), \(status), defer \(deferBy.map { "\($0)" } ?? "-"), "
        + "snooze \(snoozeBy.map { "\($0)" } ?? "-"), time \(timeAt.map { "\($0)" } ?? "-")"
        + "\(appointment ? " appointment" : ""), likely \(likely.map { "\($0)" } ?? "-"), "
        + "rank \(rank.map { "\($0)" } ?? "-"))"
    }
  }

  struct Event: CustomStringConvertible {
    /// Minutes from now to the start; for an all-day event, days from today (-1, 0 or 1).
    var startIn: Int
    var minutes: Int
    var travel: Int?
    var availability: CalendarEvent.Availability
    var cancelled: Bool
    var declined: Bool
    var allDay: Bool
    var mark: OccurrenceMark?

    var description: String {
      "event(start in \(startIn), \(minutes) min, travel \(travel.map { "\($0)" } ?? "-"), "
        + "\(availability)\(cancelled ? " cancelled" : "")\(declined ? " declined" : "")"
        + "\(allDay ? " all-day" : ""), mark \(mark.map { "\($0)" } ?? "-"))"
    }
  }

  var week: Int
  var zone: Int
  /// Minutes after Monday 00:00 of the week, local time.
  var minute: Int
  var tasks: [Task]
  var events: [Event]
  /// Days since Alpha, Beta and Garden were last worked on; nil for never.
  var unseen: [Int?]
  /// Minutes worked this week on Alpha, Beta and Garden.
  var worked: [Int]

  var description: String {
    "\(NowDraw.zones[zone]), week of \(NowDraw.weeks[week].month!)/\(NowDraw.weeks[week].day!), "
      + "Monday + \(minute) min, \(tasks), \(events), unseen \(unseen), worked \(worked)"
  }
}

/// The world a draw describes, with oracles written from the requirements.
struct PickWorld {
  let context: EngineContext
  let areas: [Area]
  let projects: [Project]

  init(_ draw: PickDraw) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: NowDraw.zones[draw.zone])!
    calendar.firstWeekday = 2
    let monday = calendar.date(from: NowDraw.weeks[draw.week])!
    let now = calendar.date(byAdding: .minute, value: draw.minute, to: monday)!
    func at(_ minutes: Int) -> Date { now.addingTimeInterval(Double(minutes) * 60) }

    let work = Area(name: "Work", kind: .work, weeklyHours: 40)
    let home = Area(name: "Home", kind: .personal, weeklyHours: 10)
    let fun = Area(name: "Free time", kind: .freeTime, weeklyHours: 8)
    let areas = [work, home, fun]
    let projects = [
      Project(name: "Alpha", areaID: work.id, share: 0.6),
      Project(name: "Beta", areaID: work.id, share: 0.2),
      Project(
        name: "Garden", areaID: home.id, share: 0.5,
        windows: [.weekly(weekdays: [1, 7], startMinute: 8 * 60, endMinute: 20 * 60)]),
      Project(name: "Old", areaID: home.id, share: 0.1, status: .someday),
    ]
    let tasks = draw.tasks.enumerated().map { index, task in
      let project = task.project >= 0 ? projects[task.project] : nil
      return TaskItem(
        title: "Task \(index)", areaID: project?.areaID ?? areas[task.area].id,
        projectID: project?.id, status: task.status, createdAt: at(-10_000 + index),
        deferUntil: task.deferBy.map(at), snoozedUntil: task.snoozeBy.map(at),
        time: task.timeAt.map(at), timedKind: task.appointment ? .appointment : .cue,
        estimate: task.likely.map { EstimateRange(min: $0, likely: $0, max: $0) },
        planRank: task.rank)
    }
    var marks: [OccurrenceKey: OccurrenceMark] = [:]
    let events = draw.events.enumerated().map { index, event in
      let start: Date
      let end: Date
      if event.allDay {
        start = calendar.date(
          byAdding: .day, value: event.startIn, to: calendar.startOfDay(for: now))!
        end = calendar.date(byAdding: .day, value: 1, to: start)!
      } else {
        start = at(event.startIn)
        end = start.addingTimeInterval(Double(event.minutes) * 60)
      }
      let key = OccurrenceKey(externalIdentifier: "E\(index)", occurrenceDate: start)
      marks[key] = event.mark
      return CalendarEvent(
        key: key, title: "Event \(index)", calendarID: "cal", start: start, end: end,
        isAllDay: event.allDay, availability: event.availability, isCancelled: event.cancelled,
        isDeclined: event.declined, travelMinutes: event.travel)
    }
    var lastWorked: [UUID: Date] = [:]
    var minutes: [UUID: Int] = [:]
    for (index, project) in projects.prefix(3).enumerated() {
      if let days = draw.unseen[index] {
        lastWorked[project.id] = calendar.date(byAdding: .day, value: -days, to: now)!
      }
      minutes[project.id] = draw.worked[index]
    }
    self.areas = areas
    self.projects = projects
    context = EngineContext(
      now: now, calendar: calendar,
      workHours: [.weekly(weekdays: [2, 3, 4, 5, 6], startMinute: 9 * 60, endMinute: 17 * 60)],
      areas: areas, projects: projects, tasks: tasks, events: events, marks: marks,
      lastWorked: lastWorked, minutesWorkedThisWeek: minutes)
  }

  func isWork(_ task: TaskItem) -> Bool { areas.first { $0.id == task.areaID }?.kind == .work }

  /// R4-Q1: an appointment takes over at its time for its likely estimate, 30 minutes by default.
  func appointmentIsDue(_ task: TaskItem) -> Bool {
    guard task.status == .next, task.timedKind == .appointment, let time = task.time else {
      return false
    }
    let end = time.addingTimeInterval(Double(task.estimate?.likely ?? 30) * 60)
    return time <= context.now && context.now < end
  }

  /// 7b and R2-Q6: an all-day busy event in Calendar is a day off, and work is excluded then.
  var isDayOff: Bool {
    context.events.contains {
      $0.isAllDay && ($0.availability == .busy || $0.availability == .unavailable)
        && !$0.isCancelled && !$0.isDeclined && context.marks[$0.key] != .skipped
        && $0.start <= context.now && context.now < $0.end
    }
  }

  /// C2, C5, C9, R4-Q1, R2-Q6: what can be done now. Only next actions, not deferred, snoozed or
  /// still in the future, not appointments, in an active project inside its window, and no work
  /// on a day off.
  func canBeDoneNow(_ task: TaskItem) -> Bool {
    let now = context.now
    guard task.status == .next, !(task.time != nil && task.timedKind == .appointment) else {
      return false
    }
    if let date = task.deferUntil, date > now { return false }
    if let date = task.snoozedUntil, date > now { return false }
    if let date = task.time, date > now { return false }
    if isWork(task) && isDayOff { return false }
    if let id = task.projectID {
      let project = projects.first { $0.id == id }!
      if project.status != .active || !project.isOpen(at: now, calendar: context.calendar) {
        return false
      }
    }
    return true
  }
}

/// A minute offset that is usually absent, so most tasks are available.
func sometimes(_ range: ClosedRange<Int>) -> Generator<Int?, Shrink.WithNil<Shrink.Integer<Int>>> {
  Gen.int(in: range).optional(valueRate: 0.25)
}

let pickTaskGen = zip(
  Gen.int(in: 0...2), Gen.int(in: -1...3),
  oneOf([TaskItem.Status.next, .next, .next, .next, .inbox, .waiting, .someday, .done, .dropped]),
  sometimes(-600...600), sometimes(-600...600), sometimes(-120...120), Gen.bool(0.3),
  sometimes(5...120), Gen.int(in: 0...5).optional
).map { area, project, status, deferBy, snoozeBy, timeAt, appointment, likely, rank in
  PickDraw.Task(
    area: area, project: project, status: status, deferBy: deferBy, snoozeBy: snoozeBy,
    timeAt: timeAt, appointment: appointment, likely: likely, rank: rank)
}

let pickEventGen = zip(
  Gen.int(in: -240...240), Gen.int(in: 5...180), sometimes(0...60),
  oneOf([CalendarEvent.Availability.busy, .busy, .free, .tentative, .unavailable]),
  Gen.bool(0.1), Gen.bool(0.1), Gen.bool(0.2),
  oneOf([nil, nil, nil, OccurrenceMark.done, .skipped])
).map { startIn, minutes, travel, availability, cancelled, declined, allDay, mark in
  PickDraw.Event(
    startIn: allDay ? (startIn % 3 + 3) % 3 - 1 : startIn, minutes: minutes, travel: travel,
    availability: availability, cancelled: cancelled, declined: declined, allDay: allDay,
    mark: mark)
}

let pickGen = zip(
  Gen.int(in: NowDraw.weeks.indices), Gen.int(in: 0...2), Gen.int(in: 0...(7 * 24 * 60 - 1)),
  pickTaskGen.array(of: 0...8), pickEventGen.array(of: 0...3),
  Gen.int(in: 0...6).optional.array(of: 3), Gen.int(in: 0...3000).array(of: 3)
).map { week, zone, minute, tasks, events, unseen, worked in
  PickDraw(
    week: week, zone: zone, minute: minute, tasks: tasks, events: events, unseen: unseen,
    worked: worked)
}

@Suite struct PickInvariants {
  @Test(
    "NOW-1 · C2, NOW-4 · R4-Q1, NOW-5 · C5 C9 R2-Q6, NOW-6 · C4, NOW-7 · Q11: Now shows one doable pick"
  )
  func nowPicksOneDoableTask() async {
    let reach = Reach()
    await checkRule(count: 2000, input: pickGen) { draw in
      let world = PickWorld(draw)
      let context = world.context
      let view = context.nowView()
      var states: Set<String> = []
      let dueAppointments = context.tasks.filter(world.appointmentIsDue)
      switch view.decision {
      case .commitment(.appointment(let task)):
        states.insert("appointment takeover")
        // NOW-4 · R4-Q1: only an appointment, at its time and for its length, takes over.
        #expect(
          world.appointmentIsDue(task), "NOW-4 · R4-Q1: \(task.title) took over and is not due")
      case .commitment(.event):
        states.insert("event takeover")
      case .task(let pick):
        states.insert(pick.reason == .cueDue ? "cue" : "pick")
        #expect(dueAppointments.isEmpty, "NOW-4 · R4-Q1: an appointment is due, Now shows a task")
        // NOW-5 · C5, C9, R4-Q1, R2-Q6: the one task shown can be done now.
        #expect(world.canBeDoneNow(pick.task), "NOW-5: picked \(pick.task.title), not doable now")
        // NOW-7 · Q11: the Waiting line names projects the pick does not serve.
        #expect(
          !view.waiting.contains { $0.id == pick.task.projectID },
          "NOW-7 · Q11: Waiting names the pick's project")
        // NOW-6 · C4: in plan order, the tier the hour favours wins when it has a doable task.
        if case .planOrder = pick.reason {
          let wantWork = context.isWorkTime
          if context.tasks.contains(where: {
            world.canBeDoneNow($0) && world.isWork($0) == wantWork
          }) {
            states.insert("tier choice")
            #expect(world.isWork(pick.task) == wantWork, "NOW-6 · C4: picked the wrong tier")
          }
        }
      case .nothing:
        states.insert("nothing")
        // NOW-1 · C2: Now is empty only when nothing can be done.
        #expect(dueAppointments.isEmpty, "NOW-1 · C2: an appointment is due, Now shows nothing")
        #expect(
          !context.tasks.contains(where: world.canBeDoneNow),
          "NOW-1 · C2: Now shows nothing while a task can be done")
      }
      if world.isDayOff && context.tasks.contains(where: { world.isWork($0) && $0.status == .next })
      {
        states.insert("work task on a day off")
      }
      if context.tasks.contains(where: {
        $0.status == .next && ($0.snoozedUntil ?? .distantPast) > context.now
      }) {
        states.insert("snoozed task")
      }
      if context.tasks.contains(where: {
        $0.status == .next && $0.projectID == world.projects[2].id
      }) {
        states.insert("windowed project task")
      }
      reach.record(states)
    }
    for shortfall in reach.shortfalls(
      after: 2000,
      [
        "appointment takeover": 0.006, "event takeover": 0.03, "pick": 0.2, "nothing": 0.05,
        "tier choice": 0.05, "work task on a day off": 0.006, "snoozed task": 0.1,
        "windowed project task": 0.1,
      ])
    {
      Issue.record("NOW inputs: \(shortfall)")
    }
  }
}
