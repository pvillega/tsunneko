import Foundation
import Testing

@testable import TaskPriorityCore

/// A fixed week: Monday 7 Dec 2026 to Sunday 13 Dec, UTC, weeks starting on Monday.
struct Week {
  static let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = 2
    return calendar
  }()

  /// `day` 0 is Monday 7 Dec.
  static func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    calendar.date(
      from: DateComponents(year: 2026, month: 12, day: 7 + day, hour: hour, minute: minute))!
  }

  static let workHours: [AvailabilityWindow] = [
    .weekly(weekdays: [2, 3, 4, 5, 6], startMinute: 9 * 60, endMinute: 17 * 60)
  ]
}

/// A Gregorian calendar in `zone`, for days when the clocks change.
func calendar(in zone: String, firstWeekday: Int = 1) -> Calendar {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: zone)!
  calendar.firstWeekday = firstWeekday
  return calendar
}

/// A clock time in `calendar`'s zone, from its date components.
func clock(_ calendar: Calendar, _ year: Int, _ month: Int, _ day: Int, _ hour: Int) -> Date {
  calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
}

struct Fixture {
  let work = Area(name: "Work", kind: .work, weeklyHours: 40)
  let home = Area(name: "Home", kind: .personal, weeklyHours: 10)
  let fun = Area(name: "Free time", kind: .freeTime, weeklyHours: 8)
  let alpha: Project
  let beta: Project
  let garden: Project

  init() {
    alpha = Project(name: "Alpha", areaID: work.id, share: 0.6)
    beta = Project(name: "Beta", areaID: work.id, share: 0.2)
    garden = Project(name: "Garden", areaID: home.id, share: 0.5)
  }

  func task(
    _ title: String, _ project: Project? = nil, area: Area? = nil, rank: Int? = nil,
    created: Date = Week.at(-7, 9)
  ) -> TaskItem {
    TaskItem(
      title: title, areaID: area?.id ?? project!.areaID, projectID: project?.id,
      createdAt: created, planRank: rank)
  }

  func context(
    now: Date, tasks: [TaskItem], events: [CalendarEvent] = [], holidays: [Holiday] = [],
    lastWorked: [UUID: Date] = [:], minutes: [UUID: Int] = [:],
    projects: [Project]? = nil
  ) -> EngineContext {
    EngineContext(
      now: now, calendar: Week.calendar, workHours: Week.workHours, holidays: holidays,
      areas: [work, home, fun], projects: projects ?? [alpha, beta, garden], tasks: tasks,
      events: events, lastWorked: lastWorked, minutesWorkedThisWeek: minutes)
  }

  /// Keeps both work projects recently worked and on share, so the starvation guard stays quiet.
  func calm(_ now: Date) -> (lastWorked: [UUID: Date], minutes: [UUID: Int]) {
    let all = [alpha, beta, garden]
    return (
      Dictionary(uniqueKeysWithValues: all.map { ($0.id, now) }),
      Dictionary(uniqueKeysWithValues: all.map { ($0.id, 10_000) })
    )
  }
}

func event(
  _ title: String, start: Date, minutes: Int = 60, travel: Int? = nil,
  availability: CalendarEvent.Availability = .busy, declined: Bool = false,
  allDay: Bool = false, id: String? = nil
) -> CalendarEvent {
  CalendarEvent(
    key: OccurrenceKey(externalIdentifier: id ?? title, occurrenceDate: start), title: title,
    calendarID: "cal", start: start, end: start.addingTimeInterval(Double(minutes) * 60),
    isAllDay: allDay, availability: availability, isDeclined: declined, travelMinutes: travel)
}

func pickedTitle(_ view: NowView) -> String? {
  switch view.decision {
  case .task(let pick): pick.task.title
  case .commitment(let commitment): "commitment: \(commitment.title)"
  case .nothing: nil
  }
}

@Suite struct NowViewScenarios {
  let f = Fixture()

  @Test func meetingWithTravelTakesOverWhenItIsTimeToLeave() {
    // Starts at 10:00 with 15 min travel: takes over from 9:45, not 10 minutes earlier.
    let meeting = event("Client visit", start: Week.at(0, 10), travel: 15)
    let tasks = [f.task("Write report", f.alpha)]
    let calm = f.calm(Week.at(0, 9))
    for (time, expected) in [
      (Week.at(0, 9, 44), "Write report"),
      (Week.at(0, 9, 45), "commitment: Client visit"),
      (Week.at(0, 10, 59), "commitment: Client visit"),
      (Week.at(0, 11), "Write report"),
    ] {
      let view = f.context(
        now: time, tasks: tasks, events: [meeting], lastWorked: calm.lastWorked,
        minutes: calm.minutes
      ).nowView()
      #expect(pickedTitle(view) == expected, "at \(time)")
    }
  }

  @Test func freeDeclinedMarkedAndInfoEventsDoNotTakeOver() {
    let now = Week.at(0, 10, 15)
    let calm = f.calm(now)
    let start = Week.at(0, 10)
    let ignored = [
      event("Focus block", start: start, availability: .free),
      event("Declined sync", start: start, declined: true),
      event("Done standup", start: start, id: "standup"),
      event("Info", start: start, id: "info-series"),
    ]
    var context = f.context(
      now: now, tasks: [f.task("Write report", f.alpha)], events: ignored,
      lastWorked: calm.lastWorked, minutes: calm.minutes)
    context.marks[OccurrenceKey(externalIdentifier: "standup", occurrenceDate: start)] = .done
    context.classifications["info-series"] = .info
    #expect(pickedTitle(context.nowView()) == "Write report")

    // The same timed event, busy and not marked, does take over.
    context.events.append(event("Real meeting", start: start))
    #expect(pickedTitle(context.nowView()) == "commitment: Real meeting")
  }

  @Test func workRanksFirstInWorkHoursAndLastOutside() {
    let tasks = [
      f.task("Mow lawn", f.garden, rank: 1),
      f.task("Write report", f.alpha, rank: 2),
    ]
    let calm = f.calm(Week.at(1, 0))
    let morning = f.context(
      now: Week.at(1, 10), tasks: tasks, lastWorked: calm.lastWorked, minutes: calm.minutes)
    let evening = f.context(
      now: Week.at(1, 19), tasks: tasks, lastWorked: calm.lastWorked, minutes: calm.minutes)
    #expect(pickedTitle(morning.nowView()) == "Write report")
    #expect(pickedTitle(evening.nowView()) == "Mow lawn")

    // Outside work hours work is ranked lower, not hidden (C4).
    let onlyWork = f.context(
      now: Week.at(1, 19), tasks: [tasks[1]], lastWorked: calm.lastWorked,
      minutes: calm.minutes)
    #expect(pickedTitle(onlyWork.nowView()) == "Write report")

    // Free time is non-work: it waits during work hours and wins in the evening.
    let leisure = [f.task("Read novel", area: f.fun, rank: 1), tasks[1]]
    #expect(
      pickedTitle(
        f.context(
          now: Week.at(1, 10), tasks: leisure, lastWorked: calm.lastWorked, minutes: calm.minutes
        ).nowView()) == "Write report")
    #expect(
      pickedTitle(
        f.context(
          now: Week.at(1, 19), tasks: leisure, lastWorked: calm.lastWorked, minutes: calm.minutes
        ).nowView()) == "Read novel")
  }

  @Test func fullHolidayExcludesWorkButHalfHolidayDoesNot() {
    let now = Week.at(2, 10)
    let calm = f.calm(now)
    let tasks = [f.task("Write report", f.alpha), f.task("Mow lawn", f.garden)]
    let holiday = f.context(
      now: now, tasks: tasks, holidays: [Holiday(day: Week.at(2, 0))],
      lastWorked: calm.lastWorked, minutes: calm.minutes)
    #expect(pickedTitle(holiday.nowView()) == "Mow lawn")
    #expect(!holiday.todayView().groups.contains { $0.area.kind == .work })

    let half = f.context(
      now: now, tasks: tasks, holidays: [Holiday(day: Week.at(2, 0), isHalf: true)],
      lastWorked: calm.lastWorked, minutes: calm.minutes)
    #expect(pickedTitle(half.nowView()) == "Write report")

    // An all-day event classified as time off is a holiday too (C27).
    var classified = f.context(
      now: now, tasks: tasks,
      events: [event("Off", start: Week.at(2, 0), minutes: 24 * 60, allDay: true, id: "off")],
      lastWorked: calm.lastWorked, minutes: calm.minutes)
    classified.classifications["off"] = .timeOff
    #expect(pickedTitle(classified.nowView()) == "Mow lawn")

    // So is an unclassified all-day event shown as busy, with no Weekly Review step (7b).
    // A free one is not, and neither is a busy one classified as a birthday.
    func allDay(_ availability: CalendarEvent.Availability) -> EngineContext {
      f.context(
        now: now, tasks: tasks,
        events: [
          event(
            "Away", start: Week.at(2, 0), minutes: 24 * 60, availability: availability,
            allDay: true, id: "away")
        ],
        lastWorked: calm.lastWorked, minutes: calm.minutes)
    }
    #expect(pickedTitle(allDay(.busy).nowView()) == "Mow lawn")
    #expect(pickedTitle(allDay(.free).nowView()) == "Write report")
    var birthday = allDay(.busy)
    birthday.classifications["away"] = .birthday
    #expect(pickedTitle(birthday.nowView()) == "Write report")

    // A half holiday marked on a day Calendar already shows as off keeps the day off (OPEN-2).
    var halfOnDayOff = allDay(.busy)
    halfOnDayOff.holidays = [Holiday(day: Week.at(2, 0), isHalf: true)]
    #expect(pickedTitle(halfOnDayOff.nowView()) == "Mow lawn")
  }

  @Test func projectUnseenForThreeWorkingDaysWins() {
    let tasks = [f.task("Alpha task", f.alpha, rank: 1), f.task("Beta task", f.beta, rank: 2)]
    var minutes = f.calm(Week.at(0, 0)).minutes
    minutes[f.beta.id] = 10_000
    // Beta was last worked on Friday 4 Dec. By Wednesday 9 Dec, Mon, Tue and Wed have passed.
    let lastWorked = [f.alpha.id: Week.at(2, 9), f.beta.id: Week.at(-3, 16)]
    let tuesday = f.context(
      now: Week.at(1, 11), tasks: tasks, lastWorked: lastWorked, minutes: minutes)
    #expect(pickedTitle(tuesday.nowView()) == "Alpha task")
    #expect(tuesday.nowView().waiting.isEmpty)

    let wednesday = f.context(
      now: Week.at(2, 11), tasks: tasks, lastWorked: lastWorked, minutes: minutes)
    let view = wednesday.nowView()
    #expect(pickedTitle(view) == "Beta task")
    #expect(
      view.decision
        == .task(Pick(task: tasks[1], reason: .starving(projectID: f.beta.id, unseenDays: 3))))

    // A holiday on Monday is not a working day, so Beta is not starving yet on Wednesday.
    let withHoliday = f.context(
      now: Week.at(2, 11), tasks: tasks, holidays: [Holiday(day: Week.at(0, 0))],
      lastWorked: lastWorked, minutes: minutes)
    #expect(pickedTitle(withHoliday.nowView()) == "Alpha task")

    // A personal project counts every day, the weekend too; a work project only working days.
    let monday = f.context(
      now: Week.at(0, 11), tasks: [],
      lastWorked: [f.garden.id: Week.at(-3, 16), f.beta.id: Week.at(-3, 16)])
    #expect(monday.unseenDays(f.garden) == 3)
    #expect(monday.unseenDays(f.beta) == nil)
  }

  /// In Santiago the clocks go forward at midnight on 6 Sep 2026, so that day starts at 1:00.
  /// Last worked Friday 4 Sep: Saturday, Sunday and Monday 7 Sep make 3 days.
  @Test func unseenDaysCountTheDayThatStartsAfterMidnight() {
    let santiago = calendar(in: "America/Santiago")
    let garden = Project(name: "Garden", areaID: f.home.id, share: 0)
    var settings = EngineSettings()
    settings.starvationWorkingDays = 1
    let context = EngineContext(
      now: clock(santiago, 2026, 9, 7, 12), calendar: santiago, areas: [f.home],
      projects: [garden], lastWorked: [garden.id: clock(santiago, 2026, 9, 4, 12)],
      settings: settings)
    #expect(context.unseenDays(garden) == 3)
  }

  @Test func starvationNeedsANextTaskAndRanksByTheWorseOfDaysAndShare() {
    // Thursday noon: exactly half of the week has gone.
    let now = Week.at(3, 12)
    // Free time is 8 h a week; a quarter of it is 60 min by Thursday noon, just the minimum.
    let painting = Project(name: "Painting", areaID: f.fun.id, share: 0.25)
    let piano = Project(name: "Piano", areaID: f.fun.id, share: 0.25)
    // 150 min expected by now; unseen 4 days and 60 min worked.
    let garden = f.garden
    // Its share is too small to count, but it is unseen 3 days.
    let reading = Project(name: "Reading", areaID: f.home.id, share: 0.1)
    let projects = [painting, piano, garden, reading, f.beta]
    let context = f.context(
      now: now, tasks: projects.map { f.task("\($0.name) task", $0) },
      lastWorked: [
        painting.id: now, piano.id: now, garden.id: Week.at(-1, 12), reading.id: Week.at(0, 12),
        f.beta.id: Week.at(-4, 12),
      ],
      minutes: [painting.id: 0, piano.id: 30, garden.id: 60, reading.id: 0, f.beta.id: 10_000],
      projects: projects)
    // Painting is below half its share; Piano has worked exactly half, which is not below.
    // Beta is unseen 5 working days. Garden's 4 days beat its share score (0.6), and Reading's
    // 3 days beat Painting's 1.
    #expect(context.starvingProjects.map(\.name) == ["Beta", "Garden", "Reading", "Painting"])

    // Beta is unseen, but with nothing to do it is not waiting for the owner.
    var tasks = context.tasks
    tasks[4].status = .done
    tasks[3].projectID = nil
    var idle = context
    idle.tasks = tasks
    #expect(idle.starvingProjects.map(\.name) == ["Garden", "Painting"])
  }

  @Test func planOrderIsRankThenDeadlineThenAge() {
    let firstNew = f.task("First", f.alpha, rank: 1, created: Week.at(-1, 9))
    let secondOld = f.task("Second", f.alpha, rank: 2, created: Week.at(-7, 9))
    let unranked = f.task("Unranked", f.alpha, created: Week.at(-9, 9))
    #expect(EngineContext.planOrder(firstNew, secondOld))
    #expect(EngineContext.planOrder(firstNew, unranked))
    #expect(!EngineContext.planOrder(unranked, firstNew))
    #expect(!EngineContext.planOrder(unranked, unranked))
  }

  @Test func projectBelowItsShareWinsAndOthersShowAsWaiting() {
    // Thursday noon: about 51% of the week has gone. Beta's share is 0.2 × 40 h, so ~245 min expected.
    let now = Week.at(3, 12)
    let tasks = [f.task("Alpha task", f.alpha, rank: 1), f.task("Beta task", f.beta, rank: 2)]
    let recent = [f.alpha.id: now, f.beta.id: now, f.garden.id: now]
    let underShare = f.context(
      now: now, tasks: tasks + [f.task("Weed beds", f.garden)], lastWorked: recent,
      minutes: [f.alpha.id: 900, f.beta.id: 60, f.garden.id: 0])
    let view = underShare.nowView()
    #expect(pickedTitle(view) == "Beta task")
    #expect(
      view.decision
        == .task(Pick(task: tasks[1], reason: .starving(projectID: f.beta.id, unseenDays: nil))))
    // Garden is starving too but is personal; it shows as waiting rather than winning in work hours.
    #expect(view.waiting.map(\.name) == ["Garden"])

    let onShare = f.context(
      now: now, tasks: tasks, lastWorked: recent,
      minutes: [f.alpha.id: 900, f.beta.id: 200, f.garden.id: 600])
    #expect(pickedTitle(onShare.nowView()) == "Alpha task")
  }

  @Test func cueStaysHiddenUntilItsTimeThenJumpsAhead() {
    var cue = f.task("Call plumber", area: f.home)
    cue.time = Week.at(0, 18)
    let tasks = [f.task("Mow lawn", f.garden, rank: 1), cue]
    let calm = f.calm(Week.at(0, 0))
    func pick(_ time: Date) -> String? {
      pickedTitle(
        f.context(now: time, tasks: tasks, lastWorked: calm.lastWorked, minutes: calm.minutes)
          .nowView())
    }
    #expect(pick(Week.at(0, 17, 59)) == "Mow lawn")
    #expect(pick(Week.at(0, 18)) == "Call plumber")
    #expect(pick(Week.at(0, 19)) == "Mow lawn")  // the hour's boost has ended
    // After the boost window it falls back into plan order (no rank, so after Mow lawn).
    #expect(pick(Week.at(0, 19, 1)) == "Mow lawn")
    // A cue never goes to Missed.
    let nextDay = f.context(now: Week.at(1, 8), tasks: tasks)
    #expect(nextDay.nowView().missed.isEmpty)
  }

  @Test func appointmentTakesOverThenGoesToMissedNextDay() {
    var dentist = f.task("Dentist", area: f.home)
    dentist.time = Week.at(0, 15)
    dentist.timedKind = .appointment
    let tasks = [f.task("Write report", f.alpha), dentist]
    let calm = f.calm(Week.at(0, 0))
    func view(_ time: Date) -> NowView {
      f.context(now: time, tasks: tasks, lastWorked: calm.lastWorked, minutes: calm.minutes)
        .nowView()
    }
    #expect(pickedTitle(view(Week.at(0, 14, 59))) == "Write report")
    #expect(pickedTitle(view(Week.at(0, 15))) == "commitment: Dentist")
    #expect(pickedTitle(view(Week.at(0, 15, 30))) == "Write report")
    #expect(view(Week.at(0, 23, 59)).missed.isEmpty)
    #expect(view(Week.at(1, 9)).missed.map(\.title) == ["Dentist"])

    // A done appointment is not missed, and one at midnight today is today's, not missed.
    var done = dentist
    done.status = .done
    var midnight = f.task("Night feed", area: f.home)
    midnight.time = Week.at(1, 0)
    midnight.timedKind = .appointment
    let later = f.context(now: Week.at(1, 9), tasks: [done, midnight]).nowView()
    #expect(later.missed.isEmpty)
  }

  @Test func closedWindowDeferAndSnoozeHideTasks() {
    let evenings = Project(
      name: "Course", areaID: f.home.id, share: 0.3,
      windows: [.weekly(weekdays: [3, 5], startMinute: 19 * 60, endMinute: 21 * 60)])
    var deferred = f.task("Deferred", area: f.home, rank: 1)
    deferred.deferUntil = Week.at(1, 20)
    var snoozed = f.task("Snoozed", area: f.home, rank: 2)
    snoozed.snoozedUntil = Week.at(1, 21)
    let course = f.task("Watch lecture", evenings, rank: 3)
    let fallback = f.task("Fallback", area: f.home, rank: 4)
    let tasks = [deferred, snoozed, course, fallback]
    let projects = [f.alpha, f.beta, f.garden, evenings]
    func pick(_ time: Date) -> String? {
      pickedTitle(f.context(now: time, tasks: tasks, projects: projects).nowView())
    }
    #expect(pick(Week.at(1, 18)) == "Fallback")
    #expect(pick(Week.at(1, 19)) == "Watch lecture")  // Tuesday 19:00, window open
    #expect(pick(Week.at(1, 20)) == "Deferred")
    #expect(pick(Week.at(2, 19, 30)) == "Deferred")  // Wednesday: window closed, defer passed
    #expect(pick(Week.at(1, 21, 30)) == "Deferred")
    // A window closes at its end time exactly.
    let window = evenings.windows[0]
    #expect(window.contains(Week.at(1, 20, 59), calendar: Week.calendar))
    #expect(!window.contains(Week.at(1, 21), calendar: Week.calendar))
    // A snooze ends at its time exactly.
    #expect(!f.context(now: Week.at(1, 20, 59), tasks: tasks).isEligibleNow(snoozed))
    #expect(f.context(now: Week.at(1, 21), tasks: tasks).isEligibleNow(snoozed))
  }

  @Test func allDayEventsShowAsStripNotTakeover() {
    let now = Week.at(4, 10)
    let calm = f.calm(now)
    let birthday = event(
      "Ana's birthday", start: Week.at(4, 0), minutes: 24 * 60, availability: .free,
      allDay: true, id: "bday")
    var context = f.context(
      now: now, tasks: [f.task("Write report", f.alpha)], events: [birthday],
      lastWorked: calm.lastWorked, minutes: calm.minutes)
    let view = context.nowView()
    #expect(pickedTitle(view) == "Write report")
    #expect(view.allDay.map(\.title) == ["Ana's birthday"])

    context.marks[birthday.key] = .done
    #expect(context.nowView().allDay.isEmpty)

    // Only today's all-day events, by title: yesterday's ends and tomorrow's starts at midnight.
    func allDay(_ title: String, day: Int) -> CalendarEvent {
      event(title, start: Week.at(day, 0), minutes: 24 * 60, availability: .free, allDay: true)
    }
    context.events = [
      allDay("Zoo trip", day: 4), allDay("Thursday fair", day: 3),
      allDay("Saturday market", day: 5),
      event("Coffee", start: Week.at(4, 15), availability: .free), birthday,
    ]
    #expect(context.nowView().allDay.map(\.title) == ["Zoo trip"])
    context.marks = [:]
    #expect(context.nowView().allDay.map(\.title) == ["Ana's birthday", "Zoo trip"])
  }
}

@Suite struct TodayViewScenarios {
  let f = Fixture()

  @Test func aTaskDeferredToMidnightIsTomorrows() {
    var midnight = f.task("Midnight", f.garden)
    midnight.deferUntil = Week.at(2, 0)
    var lateEvening = f.task("Late evening", f.garden)
    lateEvening.deferUntil = Week.at(1, 23, 59)
    let view = f.context(now: Week.at(1, 10), tasks: [midnight, lateEvening]).todayView()
    #expect(view.groups.flatMap(\.tasks).map(\.title) == ["Late evening"])
  }

  @Test func groupsNextThreeTasksPerProjectInShareOrder() {
    let now = Week.at(1, 10)
    var lunch = f.task("Book lunch", area: f.home)
    lunch.time = Week.at(1, 12)
    var dentist = f.task("Dentist", area: f.home)
    dentist.time = Week.at(1, 16)
    dentist.timedKind = .appointment
    var tomorrow = f.task("Beta later", f.beta, rank: 0)
    tomorrow.deferUntil = Week.at(2, 9)
    let tasks =
      (1...4).map { (n: Int) in f.task("Alpha \(n)", f.alpha, rank: n) }
      + [f.task("Beta 1", f.beta, rank: 1), tomorrow, f.task("Weed", f.garden), lunch, dentist]
    let view = f.context(
      now: now, tasks: tasks, events: [event("Standup", start: Week.at(1, 9, 30))]
    ).todayView()

    #expect(view.commitments.map(\.title) == ["Standup", "Dentist"])
    #expect(
      view.groups.map { $0.project?.name ?? "single: \($0.area.name)" } == [
        "Alpha", "Beta", "Garden", "single: Home",
      ])
    #expect(view.groups[0].tasks.map(\.title) == ["Alpha 1", "Alpha 2", "Alpha 3"])
    #expect(view.groups[1].tasks.map(\.title) == ["Beta 1"])
    // A cue later today counts; its time is still to come.
    #expect(view.groups[3].tasks.map(\.title) == ["Book lunch"])
    // Tasks without a project never starve, even while every project here does.
    #expect(view.groups.map(\.isStarving) == [true, true, true, false])
  }

  @Test func todayListsOnlyTodaysCommitmentsAndGroupsByWeeklyHoursThenName() {
    let zebra = Project(name: "Zebra", areaID: f.work.id, share: 0.3)
    let apple = Project(name: "Apple", areaID: f.home.id, share: 0.5)
    let mango = Project(name: "Mango", areaID: f.work.id, share: 0.3)
    let projects = [apple, zebra, mango]
    let events = [
      event("Monday late", start: Week.at(0, 23)),
      event("Lunch", start: Week.at(1, 13)),
      event("Optional", start: Week.at(1, 14), availability: .free),
      event("Wednesday early", start: Week.at(2, 0)),
    ]
    let view = f.context(
      now: Week.at(1, 10), tasks: projects.map { f.task("\($0.name) task", $0) }, events: events,
      projects: projects
    ).todayView()
    #expect(view.commitments.map(\.title) == ["Lunch"])
    // Zebra and Mango both have 12 h a week, so their names decide; Apple has 5 h.
    #expect(view.groups.map(\.project?.name) == ["Mango", "Zebra", "Apple"])
  }

  @Test func timelineCountsFreeTimeAndTheNextTakeover() {
    let now = Week.at(0, 10)
    let events = [
      event("Standup", start: Week.at(0, 9, 30), minutes: 30),
      event("Review", start: Week.at(0, 11), minutes: 60, travel: 15),
      event("Overlap", start: Week.at(0, 11, 30), minutes: 60),
      event("Focus block", start: Week.at(0, 14), availability: .free),
      event("Late call", start: Week.at(0, 17), minutes: 90),
    ]
    let alpha = f.task("Alpha 1", f.alpha)
    let context = f.context(now: now, tasks: [alpha], events: events, minutes: [f.alpha.id: 30])
    let timeline = context.dayTimeline()

    #expect(
      timeline.blocks.map(\.commitment.title) == ["Standup", "Review", "Overlap", "Late call"])
    // Work hours 9:00 to 17:00, widened to 19:00 by the call that ends at 18:30.
    #expect(timeline.range == DateInterval(start: Week.at(0, 9), end: Week.at(0, 19)))
    // 30 + 90 (11:00 to 12:30, overlap counted once) + 90; the free event is not busy.
    #expect(timeline.busyMinutes == 210)
    // 10:00 to 19:00 is 540 minutes, minus 90 and 90 still to come.
    #expect(timeline.freeMinutesLeft == 360)
    // The review takes over at 10:45, when it is time to leave for its 15 min travel.
    #expect(timeline.next?.commitment.title == "Review")
    #expect(timeline.minutesUntilLeave == 45)
    // Alpha's share is 0.6 of 40 h; 10 of the week's 168 hours have passed: 85.7 expected, 30 worked.
    #expect(context.todayView().groups.first?.minutesBehindShare == 56)
    // A project without a share has no share to fall behind on.
    let unshared = Project(name: "Side quest", areaID: f.work.id, share: 0)
    let side = f.context(
      now: now, tasks: [f.task("Side 1", unshared)], projects: [unshared]
    ).todayView()
    #expect(side.groups.map(\.project?.name) == ["Side quest"])
    #expect(side.groups.first?.minutesBehindShare == nil)
  }

  @Test func timelineShowsOnlyTodaysCommitmentsInStartOrder() {
    var dentist = f.task("Dentist", area: f.home)
    dentist.time = Week.at(1, 9)
    dentist.timedKind = .appointment
    var physio = f.task("Physio", area: f.home)
    physio.time = Week.at(0, 11)
    physio.timedKind = .appointment
    let events = [
      event("Sunday call", start: Week.at(-1, 10)),
      // Ends exactly when Monday starts, and starts exactly when Tuesday starts.
      event("Late Sunday", start: Week.at(-1, 23)),
      event("Tuesday early", start: Week.at(1, 0)),
      event("Review", start: Week.at(0, 15)),
    ]
    // Tomorrow's dentist comes first in the list and must not hide today's physio.
    let timeline = f.context(now: Week.at(0, 10), tasks: [dentist, physio], events: events)
      .dayTimeline()
    #expect(timeline.blocks.map(\.commitment.title) == ["Physio", "Review"])
    // Work hours end on the hour, and so does the strip.
    #expect(timeline.range == DateInterval(start: Week.at(0, 9), end: Week.at(0, 17)))
  }

  @Test func minFreeAndCountdownReadTheSameMinutes() {
    // The confirmed mock: 10:18, an 11:00 review without travel. The Now card's "min free", its
    // fit bar and the menu-bar countdown all read minutesUntilLeave: 42.
    let review = event("Review", start: Week.at(0, 11), minutes: 45)
    let day = f.context(now: Week.at(0, 10, 18), tasks: [], events: [review]).dayTimeline()
    #expect(day.minutesUntilLeave == 42)
  }

  /// A later commitment with travel can need leaving before an earlier one without.
  @Test func nextIsTheCommitmentToLeaveForFirstNotTheFirstToStart() {
    let call = event("Call", start: Week.at(0, 10))
    // Starts at 10:15 with an hour of travel: leave at 9:15.
    let visit = event("Site visit", start: Week.at(0, 10, 15), travel: 60)
    let day = f.context(now: Week.at(0, 9, 10), tasks: [], events: [call, visit]).dayTimeline()
    #expect(day.blocks.map(\.commitment.title) == ["Call", "Site visit"])
    #expect(day.next?.commitment.title == "Site visit")
    #expect(day.minutesUntilLeave == 5)
    #expect(day.isHeadsUp)
  }

  /// On the day the clocks go forward, work hours 9:00 to 17:00 are those clock times.
  @Test func timelineRangeKeepsClockTimesOnADaylightSavingDay() {
    let berlin = calendar(in: "Europe/Berlin")
    // Sunday 28 Mar 2027: Berlin goes from 2:00 to 3:00.
    let context = EngineContext(
      now: clock(berlin, 2027, 3, 28, 8), calendar: berlin,
      workHours: [.weekly(weekdays: [1], startMinute: 9 * 60, endMinute: 17 * 60)])
    #expect(
      context.dayTimeline().range
        == DateInterval(start: clock(berlin, 2027, 3, 28, 9), end: clock(berlin, 2027, 3, 28, 17)))
  }

  @Test func headsUpCoversTheTenMinutesBeforeLeaveByAndTheTaskStays() {
    let review = event("Review", start: Week.at(0, 11), minutes: 45)
    let lunch = event("Lunch", start: Week.at(0, 13, 30), travel: 15)
    let tasks = [f.task("Write report", f.alpha)]
    let calm = f.calm(Week.at(0, 9))
    func context(_ now: Date) -> EngineContext {
      f.context(
        now: now, tasks: tasks, events: [review, lunch], lastWorked: calm.lastWorked,
        minutes: calm.minutes)
    }
    for (time, headsUp, picked) in [
      // One second more than 10 minutes before the review: still the slim row.
      (Week.at(0, 10, 49).addingTimeInterval(59), false, "Write report"),
      (Week.at(0, 10, 50), true, "Write report"),
      (Week.at(0, 10, 59).addingTimeInterval(59), true, "Write report"),
      (Week.at(0, 11), false, "commitment: Review"),
      // Lunch counts to 13:15, its leave-by time, not to its 13:30 start.
      (Week.at(0, 13, 4).addingTimeInterval(59), false, "Write report"),
      (Week.at(0, 13, 5), true, "Write report"),
      (Week.at(0, 13, 15), false, "commitment: Lunch"),
    ] {
      #expect(context(time).dayTimeline().isHeadsUp == headsUp, "at \(time)")
      #expect(pickedTitle(context(time).nowView()) == picked, "at \(time)")
    }
  }

  @Test func countdownRunsToLeaveByAndRoundsUp() {
    let review = event("Review", start: Week.at(0, 11), minutes: 45)
    let lunch = event("Lunch", start: Week.at(0, 13, 30), travel: 15)
    func timeline(_ now: Date) -> DayTimeline {
      f.context(now: now, tasks: [], events: [review, lunch]).dayTimeline()
    }
    // 42.5 minutes before the review reads 43, never less time than there is.
    #expect(timeline(Week.at(0, 10, 17).addingTimeInterval(30)).minutesUntilLeave == 43)
    #expect(timeline(Week.at(0, 10, 55)).next?.commitment.title == "Review")
    #expect(timeline(Week.at(0, 10, 55)).minutesUntilLeave == 5)
    // Lunch has 15 min travel: count to 13:15, not to its start.
    #expect(timeline(Week.at(0, 13)).minutesUntilLeave == 15)
    // Once it is time to leave there is nothing left to count down to.
    #expect(timeline(Week.at(0, 13, 20)).minutesUntilLeave == nil)
  }

  @Test func projectWindowLaterTodayCountsButNotTomorrow() {
    let evening = Project(
      name: "Course", areaID: f.home.id, share: 0.3,
      windows: [.weekly(weekdays: [3], startMinute: 19 * 60, endMinute: 21 * 60)])
    let tasks = [f.task("Watch lecture", evening)]
    let projects = [evening]
    let tuesday = f.context(now: Week.at(1, 10), tasks: tasks, projects: projects).todayView()
    let monday = f.context(now: Week.at(0, 10), tasks: tasks, projects: projects).todayView()
    #expect(tuesday.groups.map { $0.project?.name } == ["Course"])
    #expect(monday.groups.isEmpty)
  }

  /// Found by TODAY-1: on the day the clocks go back, a window opening at 8:00 opened at 7:00 by
  /// the clock, was found closed there, and left its tasks out of Today all day.
  @Test func projectWindowOpensAtItsClockTimeOnADaylightSavingDay() {
    var madrid = Calendar(identifier: .gregorian)
    madrid.timeZone = TimeZone(identifier: "Europe/Madrid")!
    // Sunday 25 Oct 2026, 00:00 in Madrid: the clocks go back at 3:00.
    let midnight = madrid.date(from: DateComponents(year: 2026, month: 10, day: 25))!
    let garden = Project(
      name: "Garden", areaID: f.home.id, share: 0.5,
      windows: [.weekly(weekdays: [1, 7], startMinute: 8 * 60, endMinute: 20 * 60)])
    let context = EngineContext(
      now: midnight, calendar: madrid, areas: [f.home], projects: [garden],
      tasks: [f.task("Plant bulbs", garden)])
    #expect(context.todayView().groups.map { $0.project?.name } == ["Garden"])
  }

  @Test func aProjectWhoseAreaIsGoneDoesNotHideTheProjectsAfterIt() {
    let lost = Project(name: "Lost", areaID: UUID(), share: 0.5)
    let tasks = [f.task("Orphan", lost), f.task("Weed beds", f.garden)]
    let today = f.context(now: Week.at(1, 10), tasks: tasks, projects: [lost, f.garden])
    #expect(today.todayView().groups.map { $0.project?.name } == ["Garden"])
  }

  /// A project window can be a stretch of dates, such as a trip, instead of weekly hours.
  @Test func aProjectWindowOfDatesIsOpenOnlyWithinThem() {
    let trip = Project(
      name: "Trip", areaID: f.home.id, share: 0.3,
      windows: [.interval(DateInterval(start: Week.at(1, 18), end: Week.at(1, 20)))])
    let tasks = [f.task("Pack", trip, rank: 1), f.task("Fallback", area: f.home, rank: 2)]
    let projects = [f.alpha, f.beta, f.garden, trip]
    func context(_ now: Date) -> EngineContext {
      f.context(now: now, tasks: tasks, projects: projects)
    }
    func today(_ now: Date) -> [String?] {
      context(now).todayView().groups.map { $0.project?.name }
    }
    #expect(pickedTitle(context(Week.at(1, 19)).nowView()) == "Pack")
    #expect(pickedTitle(context(Week.at(1, 20, 30)).nowView()) == "Fallback")
    // Today lists it while the stretch is still to come, and not from the moment it ends.
    #expect(today(Week.at(1, 10)).contains("Trip"))
    #expect(!today(Week.at(1, 20)).contains("Trip"))
  }
}

@Suite struct PlanningScenarios {
  let f = Fixture()

  @Test func capacityIsConfiguredHoursMinusBusyTime() {
    let week = Week.calendar.dateInterval(of: .weekOfYear, for: Week.at(0, 12))!
    let meetings = [
      event("Offsite", start: Week.at(1, 9), minutes: 8 * 60),
      event("Optional", start: Week.at(2, 9), minutes: 60, availability: .free),
      event("Declined sync", start: Week.at(3, 9), minutes: 60, declined: true),
    ]
    func planned(_ minutes: Int) -> [TaskItem] {
      var task = f.task("Big", f.alpha)
      task.estimate = EstimateRange(min: minutes / 2, likely: minutes, max: minutes * 2)
      return [task]
    }
    let context = f.context(now: Week.at(0, 12), tasks: [], events: meetings)
    // 40 + 10 + 8 h = 58 h; minus the 8 h offsite = 50 h = 3000 min. The free and declined
    // events are not busy.
    #expect(context.capacity(week: week, planned: []).availableMinutes == 3000)
    #expect(context.capacity(week: week, planned: planned(2550)).level == .ok)  // 85%
    #expect(context.capacity(week: week, planned: planned(2551)).level == .amber)
    #expect(context.capacity(week: week, planned: planned(3001)).level == .red)

    // A full and a half holiday take 1.5 of 5 work days from the 40 work hours: 28 h left.
    let holidays = f.context(
      now: Week.at(0, 12), tasks: [],
      holidays: [Holiday(day: Week.at(3, 0)), Holiday(day: Week.at(4, 0), isHalf: true)])
    #expect(holidays.capacity(week: week, planned: []).availableMinutes == (28 + 18) * 60)
    let halfDay = f.context(
      now: Week.at(0, 12), tasks: [], holidays: [Holiday(day: Week.at(4, 0), isHalf: true)])
    #expect(halfDay.capacity(week: week, planned: []).availableMinutes == (36 + 18) * 60)
    // Without work days there is nothing to take a holiday from.
    var noWorkDays = holidays
    noWorkDays.workHours = []
    #expect(noWorkDays.capacity(week: week, planned: []).availableMinutes == 58 * 60)
    // Nothing planned is fine even with no time; anything planned then is over.
    #expect(Capacity(availableMinutes: 0, plannedMinutes: 0).level == .ok)
    #expect(Capacity(availableMinutes: 0, plannedMinutes: 30).level == .red)

    // A day off in Calendar covers its own day only, not the next one it ends at.
    let dayOff = event("Day off", start: Week.at(2, 0), minutes: 24 * 60, allDay: true)
    let calendarOff = f.context(now: Week.at(0, 12), tasks: [], events: [dayOff])
    #expect(calendarOff.capacity(week: week, planned: []).availableMinutes == (32 + 18) * 60)
  }

  @Test func limitsWarnOnlyAboveDefaults() {
    let fiveWork = (1...5).map { Project(name: "W\($0)", areaID: f.work.id, share: 0.1) }
    let fivePersonal = (1...5).map { Project(name: "P\($0)", areaID: f.home.id, share: 0.1) }
    let someday = Project(name: "Later", areaID: f.work.id, share: 0, status: .someday)
    // Long-term and closed goals do not count: 3 near-term active goals against a limit of 2.
    let goals =
      (1...3).map { Goal(name: "G\($0)", areaID: f.home.id, horizon: .nextTwoYears) } + [
        Goal(name: "Vision", areaID: f.home.id, horizon: .longTerm),
        Goal(name: "Done", areaID: f.home.id, horizon: .thisYear, status: .achieved),
      ]
    let warnings = limitWarnings(
      areas: [f.work, f.home], projects: fiveWork + [someday] + fivePersonal,
      goals: goals, capacity: Capacity(availableMinutes: 100, plannedMinutes: 101),
      dailyPlanCount: 5)
    #expect(
      warnings == [
        .goals(areaID: f.home.id, count: 3, limit: 2),
        .activeProjects(kind: .personal, count: 5, limit: 4),
        .plannedHours(load: 1.01, limit: 1),
      ])

    // Exactly at a limit is fine; free-time projects never count.
    let sixWork = fiveWork + [Project(name: "W6", areaID: f.work.id, share: 0.1)]
    let freeTime = (1...3).map { Project(name: "F\($0)", areaID: f.fun.id, share: 0.1) }
    let twoGoals = (1...2).map { Goal(name: "G\($0)", areaID: f.work.id, horizon: .thisYear) }
    let atLimits = limitWarnings(
      areas: [f.work, f.home, f.fun], projects: sixWork + Array(fivePersonal.prefix(4)) + freeTime,
      goals: twoGoals, capacity: Capacity(availableMinutes: 100, plannedMinutes: 100),
      dailyPlanCount: 6)
    #expect(
      atLimits == [
        .activeProjects(kind: .work, count: 6, limit: 5), .dailyPlan(count: 6, limit: 5),
      ])
  }

  @Test func snoozePresets() {
    let calendar = Week.calendar
    #expect(SnoozePreset.oneHour.until(from: Week.at(1, 10), calendar: calendar) == Week.at(1, 11))
    #expect(
      SnoozePreset.laterToday.until(from: Week.at(1, 10), calendar: calendar) == Week.at(1, 13))
    #expect(
      SnoozePreset.laterToday.until(from: Week.at(1, 22), calendar: calendar) == Week.at(2, 9))
    #expect(SnoozePreset.tomorrow.until(from: Week.at(1, 10), calendar: calendar) == Week.at(2, 9))
    #expect(SnoozePreset.nextWeek.until(from: Week.at(1, 10), calendar: calendar) == Week.at(7, 9))
  }

  /// Overlapping meetings take their time once, and marking one done or skipped does not give
  /// its time back: marks affect outcomes, not scheduled load.
  @Test func capacityCountsOverlapsOnceAndIgnoresMarks() {
    let week = Week.calendar.dateInterval(of: .weekOfYear, for: Week.at(0, 12))!
    let meetings = [
      event("Sync", start: Week.at(1, 10), minutes: 60),
      event("Overlap", start: Week.at(1, 10, 30), minutes: 60),
      event("Done talk", start: Week.at(2, 10), minutes: 120),
    ]
    var context = f.context(now: Week.at(0, 12), tasks: [], events: meetings)
    context.marks = [meetings[2].key: .done]
    // 58 h = 3480 min, minus 10:00 to 11:30 (90) and the marked talk's 120.
    #expect(context.capacity(week: week, planned: []).availableMinutes == 3480 - 90 - 120)
  }

  /// Tomorrow and Next week land at 9:00 by the clock on the day the clocks go forward.
  @Test func snoozeMorningsKeepClockTimeOnADaylightSavingDay() {
    let newYork = calendar(in: "America/New_York")
    // Sunday 14 Mar 2027: New York goes from 2:00 to 3:00.
    let nineOnSunday = clock(newYork, 2027, 3, 14, 9)
    let saturday = clock(newYork, 2027, 3, 13, 20)
    #expect(SnoozePreset.tomorrow.until(from: saturday, calendar: newYork) == nineOnSunday)
    let wednesday = clock(newYork, 2027, 3, 10, 20)
    #expect(SnoozePreset.nextWeek.until(from: wednesday, calendar: newYork) == nineOnSunday)
  }

  @Test func fvpOrdersByRepeatedPreferenceChains() {
    // Forster's worked example shape: the owner's true preference is the reverse alphabet,
    // except "a" which they always want least. FVP must recover the full preference order.
    let items = ["a", "b", "c", "d", "e"]
    let preference = ["e", "d", "c", "b", "a"]
    var session = FVPSession(items: items)
    var questions = 0
    while let question = session.question {
      questions += 1
      let prefer =
        preference.firstIndex(of: question.candidate)! < preference.firstIndex(
          of: question.benchmark)!
      session.answer(preferCandidate: prefer)
    }
    #expect(session.ordered == preference)
    #expect(questions < 15)

    var empty = FVPSession<String>(items: [])
    #expect(empty.question == nil)
    empty.answer(preferCandidate: true)
    #expect(empty.ordered.isEmpty)
  }

  @Test func fvpKeepsListOrderWhenNothingIsPreferred() {
    var session = FVPSession(items: [1, 2, 3, 4])
    while session.question != nil { session.answer(preferCandidate: false) }
    #expect(session.ordered == [1, 2, 3, 4])
  }
}

@Suite struct RitualScenarios {
  let calendar = Week.calendar

  @Test func dailyBannerShowsFromTriggerAndExpiresAfterFourHours() {
    let planning = Ritual.dailyPlanning()
    #expect(planning.dueTrigger(now: Week.at(1, 8, 59), lastActed: nil, calendar: calendar) == nil)
    #expect(
      planning.dueTrigger(now: Week.at(1, 9), lastActed: nil, calendar: calendar) == Week.at(1, 9))
    #expect(planning.dueTrigger(now: Week.at(1, 12, 59), lastActed: nil, calendar: calendar) != nil)
    #expect(planning.dueTrigger(now: Week.at(1, 13), lastActed: nil, calendar: calendar) == nil)
    // Done or skipped at or after today's trigger hides it; acting yesterday does not.
    #expect(
      planning.dueTrigger(now: Week.at(1, 10), lastActed: Week.at(1, 9), calendar: calendar) == nil)
    #expect(
      planning.dueTrigger(now: Week.at(1, 10), lastActed: Week.at(1, 9, 5), calendar: calendar)
        == nil)
    #expect(
      planning.dueTrigger(now: Week.at(1, 10), lastActed: Week.at(0, 9, 5), calendar: calendar)
        == Week.at(1, 9))
    // Not on weekends.
    #expect(planning.dueTrigger(now: Week.at(5, 10), lastActed: nil, calendar: calendar) == nil)
  }

  /// A ritual on the day the clocks go forward triggers at its clock time.
  @Test func ritualsTriggerAtClockTimeOnADaylightSavingDay() {
    let berlin = TaskPriorityCoreTests.calendar(in: "Europe/Berlin")
    let evening = clock(berlin, 2027, 3, 28, 18)
    let review = Ritual.weeklyReview(weekday: 1, minute: 15 * 60)
    #expect(review.lastTrigger(before: evening, calendar: berlin) == clock(berlin, 2027, 3, 28, 15))
    let annual = Ritual.annualReview(date: MonthDay(month: 3, day: 28), minute: 15 * 60)
    #expect(annual.lastTrigger(before: evening, calendar: berlin) == clock(berlin, 2027, 3, 28, 15))
  }

  @Test func weeklyReviewStaysUpToTwoDays() {
    let review = Ritual.weeklyReview()  // Friday 15:00
    #expect(
      review.dueTrigger(now: Week.at(4, 15), lastActed: nil, calendar: calendar) == Week.at(4, 15))
    #expect(review.dueTrigger(now: Week.at(6, 14, 59), lastActed: nil, calendar: calendar) != nil)
    #expect(review.dueTrigger(now: Week.at(6, 15), lastActed: nil, calendar: calendar) == nil)
  }
}

@Test func occurrenceKeyStripsDetachedSuffix() {
  let date = Week.at(0, 10)
  #expect(
    OccurrenceKey(externalIdentifier: "ABC/RID=123456", occurrenceDate: date)
      == OccurrenceKey(externalIdentifier: "ABC", occurrenceDate: date))
}

@Test func calendarLoadCountsOnlyWhatFallsOnTheDay() {
  let f = Fixture()
  let tuesday = LocalDay(year: 2026, month: 12, day: 8)
  let mondayOff = event("Monday off", start: Week.at(0, 0), minutes: 24 * 60, allDay: true)
  let tuesdayOff = event("Tuesday off", start: Week.at(1, 0), minutes: 24 * 60, allDay: true)
  let wednesdayOff = event("Wednesday off", start: Week.at(2, 0), minutes: 24 * 60, allDay: true)
  let monday = event("Monday call", start: Week.at(0, 20), travel: 5)
  let overnight = event("Night shift", start: Week.at(0, 23, 30), travel: 10)
  let meeting = event("Meeting", start: Week.at(1, 10), minutes: 45, travel: 15)
  let wednesday = event("Wednesday call", start: Week.at(2, 9), travel: 20)
  let load = f.context(now: Week.at(1, 12), tasks: []).calendarLoad(
    [mondayOff, tuesdayOff, wednesdayOff, monday, overnight, meeting, wednesday], on: tuesday)
  // Only Tuesday's half hour of the night shift counts; its travel stays on Monday.
  #expect(load.minutes == 30 + 45)
  #expect(load.travelMinutes == 15)
  #expect(load.commitments == [meeting.key])
  // An all-day event ends where the next day starts and still belongs to its own day.
  #expect(load.timeOff == [tuesdayOff.key])
}

@Test func aCommitmentStartingAtMidnightCountsWithItsTravelOnThatDay() {
  let f = Fixture()
  let flight = event("Early flight", start: Week.at(1, 0), minutes: 30, travel: 40)
  let load = f.context(now: Week.at(1, 12), tasks: []).calendarLoad(
    [flight], on: LocalDay(year: 2026, month: 12, day: 8))
  #expect(load.commitments == [flight.key])
  #expect(load.travelMinutes == 40)
}

@Test func aWeekWithNoHoursAndNothingPlannedIsNotOverCapacity() {
  let empty = Capacity(availableMinutes: 0, plannedMinutes: 0)
  // Weekly review hides a load that is not finite; it is never NaN.
  #expect(empty.load == .infinity)
  #expect(
    limitWarnings(areas: [], projects: [], goals: [], capacity: empty, dailyPlanCount: 0).isEmpty)
}

@Test func planOrderPutsADeadlineFirstWhenNeitherTaskIsRanked() {
  let f = Fixture()
  // By age alone the older task would come first.
  var older = f.task("Older", f.alpha, created: Week.at(-9, 9))
  var newer = f.task("Newer", f.alpha, created: Week.at(-1, 9))
  newer.deadline = Week.at(2, 17)
  #expect(EngineContext.planOrder(newer, older))
  #expect(!EngineContext.planOrder(older, newer))
  older.deadline = Week.at(4, 17)
  #expect(EngineContext.planOrder(newer, older))
  #expect(!EngineContext.planOrder(older, newer))
}

@Test func onlyEventsInTheChosenCalendarsAreCommitments() {
  let f = Fixture()
  let standup = event("Standup", start: Week.at(1, 9))
  var dinner = event("Dinner", start: Week.at(1, 19))
  dinner.calendarID = "family"
  var context = f.context(now: Week.at(1, 8), tasks: [])
  let tuesday = LocalDay(year: 2026, month: 12, day: 8)
  #expect(
    Set(context.calendarLoad([standup, dinner], on: tuesday).commitments) == [
      standup.key, dinner.key,
    ])
  context.commitmentCalendarIDs = ["cal"]
  #expect(context.calendarLoad([standup, dinner], on: tuesday).commitments == [standup.key])
}
