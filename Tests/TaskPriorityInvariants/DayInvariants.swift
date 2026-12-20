import Foundation
import PropertyBased
import TaskPriorityCore
import Testing

extension PickWorld {
  var endOfToday: Date {
    context.calendar.date(
      byAdding: .day, value: 1, to: context.calendar.startOfDay(for: context.now))!
  }

  /// C10, R2-Q4: what can be done at some point today: a next action, not an appointment,
  /// available before midnight, in an active project whose window opens today, and no work on a
  /// day off.
  func couldBeDoneToday(_ task: TaskItem) -> Bool {
    guard task.status == .next, !(task.time != nil && task.timedKind == .appointment) else {
      return false
    }
    let earliest = [task.deferUntil, task.snoozedUntil, task.time].compactMap { $0 }
      .reduce(context.now, max)
    guard earliest < endOfToday else { return false }
    if isWork(task) && isDayOff { return false }
    if let id = task.projectID {
      let project = projects.first { $0.id == id }!
      guard project.status == .active else { return false }
      // Garden is open on weekends from 8:00 to 20:00 only.
      if project.name == "Garden" {
        let weekday = context.calendar.component(.weekday, from: context.now)
        let closes = context.calendar.date(
          bySettingHour: 20, minute: 0, second: 0, of: context.now)!
        guard [1, 7].contains(weekday), earliest < closes else { return false }
      }
    }
    return true
  }
}

/// A world, and a project in it that gets more work recorded.
let moreWorkGen = zip(pickGen, Gen.int(in: 0...2), Gen.int(in: 0...3000), Gen.bool)

@Suite struct DayInvariants {
  @Test("NOW-8 · C6, Q11: more work on a project never makes it starving")
  func moreWorkNeverStarves() async {
    let reach = Reach()
    await propertyCheck(count: 1000, input: moreWorkGen) { draw, index, extra, justNow in
      let world = PickWorld(draw)
      let project = world.projects[index]
      var busier = world.context
      busier.minutesWorkedThisWeek[project.id, default: 0] += extra
      if justNow { busier.lastWorked[project.id] = busier.now }
      let before = world.context.starvingProjects.contains { $0.id == project.id }
      let after = busier.starvingProjects.contains { $0.id == project.id }
      if before { reach.record(["starving before"]) } else { reach.record([]) }
      #expect(
        !after || before, "NOW-8 · Q11: \(project.name) starves after \(extra) more minutes of work"
      )
    }
    for shortfall in reach.shortfalls(after: 1000, ["starving before": 0.05]) {
      Issue.record("NOW-8 inputs: \(shortfall)")
    }
  }

  @Test(
    "TODAY-1 · C10, R2-Q4: Today lists up to 3 doable tasks per project, and Now's pick's group")
  func todayListsDoableTasks() async {
    let reach = Reach()
    await propertyCheck(count: 2000, input: pickGen) { draw in
      let world = PickWorld(draw)
      let today = world.context.todayView()
      var states: Set<String> = []
      for group in today.groups {
        #expect(group.tasks.count <= 3, "TODAY-1 · R2-Q4: a group lists \(group.tasks.count) tasks")
        if group.project != nil { states.insert("project group") }
        for task in group.tasks {
          #expect(world.couldBeDoneToday(task), "TODAY-1 · C10: \(task.title) can't be done today")
          #expect(task.projectID == group.project?.id, "TODAY-1: \(task.title) in the wrong group")
        }
      }
      // And the other way round: a task that can be done today is listed, unless its group is
      // already full.
      for task in world.context.tasks where world.couldBeDoneToday(task) {
        let group = today.groups.first {
          $0.project?.id == task.projectID && ($0.project != nil || $0.area.id == task.areaID)
        }
        let listed = group.map { $0.tasks.contains(task) || $0.tasks.count == 3 } ?? false
        if task.projectID == world.projects[2].id { states.insert("windowed task listed") }
        #expect(listed, "TODAY-1 · C10: \(task.title) can be done today but Today leaves it out")
      }
      if case .task(let pick) = world.context.nowView().decision {
        states.insert("pick")
        // What Now picks can be done now, so Today has a group for its project or area.
        let listed = today.groups.contains {
          $0.project?.id == pick.task.projectID
            && ($0.project != nil || $0.area.id == pick.task.areaID)
        }
        #expect(listed, "TODAY-1 · C10: Today has no group for Now's pick \(pick.task.title)")
      }
      reach.record(states)
    }
    for shortfall in reach.shortfalls(
      after: 2000, ["project group": 0.2, "pick": 0.2, "windowed task listed": 0.025])
    {
      Issue.record("TODAY-1 inputs: \(shortfall)")
    }
  }

  @Test("TIME-1 · one countdown rule, 10 Dec 2026: countdowns end at leave-by, minutes rounded up")
  func countdownsEndAtLeaveBy() async {
    let reach = Reach()
    await propertyCheck(count: 2000, input: zip(pickGen, Gen.int(in: 0...59))) {
      draw, pastTheMinute in
      let world = PickWorld(draw)
      // Seconds past the minute, so rounding up and rounding down give different minutes.
      var context = world.context
      context.now = context.now.addingTimeInterval(Double(pastTheMinute))
      let now = context.now
      let startOfToday = context.calendar.startOfDay(for: now)
      let endOfToday = context.calendar.date(byAdding: .day, value: 1, to: startOfToday)!
      // Today's commitments with their leave-by times, from the requirements.
      let events = context.events.filter {
        Requirement.takesOver($0, marks: context.marks) && $0.start < endOfToday
          && $0.end > startOfToday
      }.map { (start: $0.start, leaveBy: Requirement.leaveBy($0)) }
      let appointments = context.tasks.filter {
        $0.status == .next && $0.timedKind == .appointment && $0.time != nil
          && context.calendar.isDate($0.time!, inSameDayAs: now)
      }.map { (start: $0.time!, leaveBy: $0.time!) }
      let ahead = (events + appointments).filter { $0.leaveBy > now }
      let timeline = context.dayTimeline()
      guard let next = timeline.next else {
        #expect(ahead.isEmpty, "TIME-1: \(ahead.count) commitments ahead, no countdown")
        reach.record([])
        return
      }
      var states: Set<String> = ["countdown"]
      #expect(
        ahead.contains { $0.start == next.start && $0.leaveBy == next.leaveBy },
        "TIME-1: the countdown runs to \(next.leaveBy), not a commitment's leave-by")
      let seconds = next.leaveBy.timeIntervalSince(now)
      let minutes = timeline.minutesUntilLeave ?? -1
      // Rounded up: never less time than there is, and less than a minute more.
      #expect(
        Double(minutes) * 60 >= seconds && Double(minutes) * 60 < seconds + 60,
        "TIME-1: \(minutes) min shown for \(seconds) s to leave-by")
      #expect(
        timeline.isHeadsUp == (seconds <= 600),
        "TIME-1 · 10 Dec 2026: heads-up in the 10 min before")
      if seconds <= 600 { states.insert("heads-up") }
      if next.leaveBy < next.start { states.insert("travel") }
      reach.record(states)
    }
    for shortfall in reach.shortfalls(
      after: 2000, ["countdown": 0.1, "heads-up": 0.005, "travel": 0.02])
    {
      Issue.record("TIME-1 inputs: \(shortfall)")
    }
  }

  @Test("CAP-1 · Q14, R2-Q6: amber above 85%, red above 100%; a holiday never adds capacity")
  func capacityLevelsAndHolidays() async {
    let reach = Reach()
    await propertyCheck(
      count: 1000, input: zip(pickGen, Gen.int(in: 0...6), Gen.bool, Gen.int(in: 1...60))
    ) {
      draw, day, isHalf, scale in
      let world = PickWorld(draw)
      let context = world.context
      let week = context.calendar.dateInterval(of: .weekOfYear, for: context.now)!
      // Scaled estimates, so plans run from nearly empty to well over capacity.
      let planned = context.tasks.map { task in
        var task = task
        let likely = (task.estimate?.likely ?? 30) * scale
        task.estimate = EstimateRange(min: likely, likely: likely, max: likely)
        return task
      }
      let capacity = context.capacity(week: week, planned: planned)
      let load = Double(capacity.plannedMinutes) / Double(capacity.availableMinutes)
      let expected: Capacity.Level =
        capacity.plannedMinutes == 0 ? .ok : load > 1 ? .red : load > 0.85 ? .amber : .ok
      #expect(capacity.level == expected, "CAP-1 · Q14: load \(load) shows \(capacity.level)")
      var withHoliday = context
      let holiday = context.calendar.date(byAdding: .day, value: day, to: week.start)!
      // OPEN-2: a half holiday marked on a day Calendar already shows as a day off (an all-day busy
      // event, 7b) replaces that day off, so capacity rises and work returns. Which one wins is
      // not decided yet; until it is, only that case is left out.
      let calendarDayOff = context.events.contains {
        $0.isAllDay && ($0.availability == .busy || $0.availability == .unavailable)
          && !$0.isCancelled && !$0.isDeclined && context.marks[$0.key] != .skipped
          && $0.start <= holiday && holiday < $0.end
      }
      if isHalf && calendarDayOff {
        reach.record(["OPEN-2 skipped"])
        return
      }
      withHoliday.holidays.append(Holiday(day: holiday, isHalf: isHalf))
      let less = withHoliday.capacity(week: week, planned: planned)
      #expect(
        less.availableMinutes <= capacity.availableMinutes,
        "CAP-1 · R2-Q6: a holiday raised capacity from \(capacity.availableMinutes) to \(less.availableMinutes)"
      )
      var states: Set<String> = [capacity.level.rawValue]
      if less.availableMinutes < capacity.availableMinutes {
        states.insert("holiday removed hours")
      }
      reach.record(states)
    }
    for shortfall in reach.shortfalls(
      after: 1000, ["ok": 0.2, "amber": 0.02, "red": 0.1, "holiday removed hours": 0.3])
    {
      Issue.record("CAP-1 inputs: \(shortfall)")
    }
  }
}
