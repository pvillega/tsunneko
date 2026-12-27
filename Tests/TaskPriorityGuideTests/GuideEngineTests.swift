import Foundation
import TaskPriorityCore
import Testing

@testable import TaskPriorityGuide

private let calendar: Calendar = {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: "UTC")!
  calendar.firstWeekday = 2
  return calendar
}()

/// `day` 0 is Monday 7 Dec 2026, UTC.
private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
  calendar.date(
    from: DateComponents(
      year: 2026, month: 12, day: 7 + day, hour: hour, minute: minute, second: second))!
}

private let packs = try! GuidePack.bundled()
private let generic = try! GuidePack.generic()
private let tsunneko = packs.first { $0.id == "tsunneko" }!

private func engine(_ chattiness: GuideChattiness = .normal, pack: GuidePack = tsunneko)
  -> GuideEngine
{
  var settings = GuideSettings()
  settings.chattiness = chattiness
  return GuideEngine(pack: pack, generic: generic, settings: settings, calendar: calendar)
}

/// A seeded generator (SplitMix64), so random line choices repeat from run to run.
private struct Seeded: RandomNumberGenerator {
  var state: UInt64
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}

/// A work-day snapshot for a menu opened at `opened`, with 9:00 to 17:30 work hours.
private func snapshot(_ opened: Date, _ edit: (inout GuideSnapshot) -> Void = { _ in })
  -> GuideSnapshot
{
  var snapshot = GuideSnapshot(menuOpenedAt: opened)
  let day = calendar.startOfDay(for: opened)
  let hours = DateInterval(
    start: day.addingTimeInterval(9 * 3600), end: day.addingTimeInterval(17.5 * 3600))
  snapshot.workHoursToday = hours
  snapshot.isWorkTime = hours.contains(opened) && opened < hours.end
  snapshot.lastActivity = opened
  edit(&snapshot)
  return snapshot
}

private func task(_ id: String) -> GuideTask { GuideTask(id: id, title: "Task \(id)") }

private func fullInbox(_ snapshot: inout GuideSnapshot) { snapshot.inboxCount = 12 }

private func done(_ id: String = "d", created: Date = at(0, 8)) -> GuideEvent {
  .completed(task(id), createdAt: created)
}

@Suite struct GuideEngineTests {
  /// Each situation needs a second distinct line in the mascot's voice, even when optional
  /// values are missing. The shared pool must also have a line that fits.
  @Test func everySituationHasAnOwnLineForEveryMascotAndAGenericLine() {
    let now = at(0, 12, 30)
    let area = UUID()
    let cases: [(GuideTrigger, String, (inout GuideSnapshot) -> Void)] = [
      (.overdue, "deadline", { $0.deadlinesPassed = [.init(task: task("a"), due: at(0, 8))] }),
      (.overdue, "missed", { $0.missedAppointments = [.init(task: task("a"), due: at(-1, 15))] }),
      (
        .headsUp, "event",
        { $0.nextCommitment = .init(id: "e", title: "Standup", takeover: at(0, 12, 40)) }
      ),
      (.headsUp, "cue", { $0.cuesDue = [.init(task: task("c"), at: at(0, 12, 30))] }),
      (.headsUp, "follow-up", { $0.followUpsDue = [.init(task: task("w"), at: at(0, 9))] }),
      (
        .overLimit, "projects",
        { $0.limitWarnings = [.activeProjects(kind: .work, count: 6, limit: 5)] }
      ),
      (
        .overLimit, "goals",
        {
          $0.limitWarnings = [.goals(areaID: area, count: 3, limit: 2)]
          $0.areaNames = [area: "Work"]
        }
      ),
      (
        .overLimit, "goals without an area name",
        { $0.limitWarnings = [.goals(areaID: area, count: 3, limit: 2)] }
      ),
      (.overLimit, "hours", { $0.limitWarnings = [.plannedHours(load: 1.2, limit: 1)] }),
      (.overLimit, "no capacity", { $0.capacityLoad = .infinity }),
      (.overLimit, "plan", { $0.limitWarnings = [.dailyPlan(count: 7, limit: 5)] }),
      (.overLimit, "amber", { $0.capacityLoad = 0.9 }),
      (.inboxGrowing, "count", fullInbox),
      (
        .inboxGrowing, "age",
        {
          $0.inboxCount = 2
          $0.oldestInboxItem = at(-5, 10)
        }
      ),
      (
        .projectStarving, "unseen",
        {
          $0.starving = [
            .init(projectID: area, name: "Garden", isWork: false, unseenDays: 4, share: 0.1)
          ]
        }
      ),
      (
        .projectStarving, "behind share",
        {
          $0.starving = [
            .init(projectID: area, name: "Garden", isWork: false, unseenDays: nil, share: 0.1)
          ]
        }
      ),
      (
        .freeGap, "gap",
        {
          $0.minutesUntilTakeover = 50
          $0.pick = .init(task: task("p"), likelyMinutes: 30)
        }
      ),
      (.idle, "snoozed", { $0.repeatedlySnoozed = task("s") }),
      (.idle, "idle", { $0.lastActivity = at(0, 6) }),
    ]
    let rituals = Ritual.Kind.allCases.map { kind in
      (
        GuideTrigger.ritualDue, kind.rawValue,
        { (snapshot: inout GuideSnapshot) in
          snapshot.dueRituals = [.init(kind: kind, trigger: at(0, 9), expiryHours: 4)]
        }
      )
    }
    let evenings = [0, 1, 3].map { done in
      (
        GuideTrigger.endOfDay, "end of day, \(done) done",
        snapshot(at(0, 18)) { $0.doneToday = done }, [GuideEvent](), GuideMemory()
      )
    }
    let estimate = EstimateRange(min: 20, likely: 30, max: 40)
    let completions: [(String, Int, GuideEvent)] = [
      ("done", 1, done()),
      ("milestone", 3, done()),
      ("since weekday", 1, done(created: at(-3, 9))),
      (
        "on estimate", 1,
        .completed(task("d"), createdAt: at(0, 8), estimate: estimate, minutesWorked: 30)
      ),
    ]
    // The overdue remark outranks the welcome, so it must have spoken already today.
    var overdueSpoke = GuideMemory()
    overdueSpoke.fired["overdue:a"] = now
    var peaked = GuideMemory()
    peaked.inboxPeak = 8
    let weekStats = { (last: Int, before: Int, best: Int) -> (inout GuideSnapshot) -> Void in
      {
        $0.stats.doneLastWeek = last
        $0.stats.doneWeekBeforeLast = before
        $0.stats.bestWeekBeforeLast = best
      }
    }
    let reactions: [(GuideTrigger, String, GuideSnapshot, [GuideEvent], GuideMemory)] = [
      (.taskCompleted, "clear", snapshot(now) { $0.nowIsEmpty = true }, [done()], GuideMemory()),
      (
        .statsMilestone, "total",
        snapshot(now) {
          $0.doneToday = 1
          $0.stats.doneTotal = 100
        }, [done()],
        GuideMemory()
      ),
      (
        .statsMilestone, "streak",
        snapshot(now) {
          $0.doneToday = 1
          $0.stats.streakDays = 10
        }, [done()],
        GuideMemory()
      ),
      (
        .statsMilestone, "week record",
        snapshot(now) {
          $0.doneToday = 1
          $0.doneThisWeek = 12
          $0.stats.bestWeekBefore = 8
        }, [done()], GuideMemory()
      ),
      (
        .statsMilestone, "day record",
        snapshot(now) {
          $0.doneToday = 6
          $0.stats.bestDayBefore = 4
        }, [done()], GuideMemory()
      ),
      (
        .achievementUnlocked, "achievement", snapshot(now),
        [.achievementUnlocked(id: "early", name: "Early Bird")], GuideMemory()
      ),
      (.inboxCleared, "inbox cleared", snapshot(now), [.clarified], peaked),
      (
        .projectSwapped, "swap", snapshot(now), [.swapped(projectID: "p", name: "Garden")],
        GuideMemory()
      ),
      (
        .taskDropped, "drop", snapshot(now), [.dropped(task("x"), createdAt: at(-20, 9))],
        GuideMemory()
      ),
      (
        .goalClosed, "goal achieved", snapshot(now),
        [.goalClosed(id: "g", name: "Run 10k", achieved: true)], GuideMemory()
      ),
      (
        .goalClosed, "goal dropped", snapshot(now),
        [.goalClosed(id: "g", name: "Run 10k", achieved: false)], GuideMemory()
      ),
      (.welcomeBack, "away", snapshot(now) { $0.daysAway = 4 }, [], GuideMemory()),
      (.welcomeBack, "away long", snapshot(now) { $0.daysAway = 9 }, [], GuideMemory()),
      (
        .welcomeBack, "away with backlog",
        snapshot(now) {
          $0.daysAway = 4
          $0.deadlinesPassed = [.init(task: task("a"), due: at(-5, 8))]
        }, [], overdueSpoke
      ),
      (.weekRecap, "recap", snapshot(now, weekStats(5, 5, 8)), [], GuideMemory()),
      (.weekRecap, "recap record", snapshot(now, weekStats(9, 5, 6)), [], GuideMemory()),
      (.weekRecap, "recap better", snapshot(now, weekStats(6, 4, 8)), [], GuideMemory()),
      (.weekRecap, "recap quiet", snapshot(now, weekStats(0, 4, 8)), [], GuideMemory()),
      (
        .streaksSafe, "streaks safe before days off", snapshot(now) { $0.streaksPauseNext = true },
        [], GuideMemory()
      ),
    ]
    let finished = Ritual.Kind.allCases.flatMap { kind in
      [false, true].map { skipped in
        (
          GuideTrigger.ritualFinished, "\(kind.rawValue)\(skipped ? " skipped" : " finished")",
          snapshot(now) {
            $0.doneToday = 2
            $0.doneThisWeek = 5
          }, [GuideEvent.ritualFinished(kind, skipped: skipped)], GuideMemory()
        )
      }
    }
    let checkIns = GoalCheckIn.Rating.allCases.map { rating in
      (
        GuideTrigger.goalCheckedIn, "check-in \(rating.rawValue)", snapshot(now),
        [GuideEvent.goalCheckedIn(name: "Run 10k", rating: rating)], GuideMemory()
      )
    }
    let situations =
      (cases + rituals).map { ($0.0, $0.1, snapshot(now, $0.2), [GuideEvent](), GuideMemory()) }
      + evenings
      + completions.map { name, count, event in
        (
          GuideTrigger.taskCompleted, name, snapshot(now) { $0.doneToday = count }, [event],
          GuideMemory()
        )
      } + reactions + finished + checkIns
    for (trigger, name, situation, events, memory) in situations {
      let opened = situation.menuOpenedAt
      for pack in packs {
        let engine = engine(pack: pack)
        let candidate = engine.candidates(
          situation, events: events, memory: memory, now: opened
        ).first
        #expect(candidate?.trigger == trigger, "\(name)")
        guard let candidate else { continue }
        let own = engine.eligible(pack.lines, for: candidate)
        #expect(
          Set(own.map { $0.filled(with: candidate.values) }).count >= 2,
          "\(pack.id) needs two different lines for \(name)"
        )
        #expect(
          !engine.eligible(generic, for: candidate).isEmpty, "generic has no line for \(name)")
        var memory = memory
        let bubble = engine.decide(situation, events: events, memory: &memory, now: opened)
        #expect(bubble?.text.contains("{") == false, "\(name): \(bubble?.text ?? "")")
      }
    }
  }

  @Test func overdueOutranksARitualAndTheRitualSpeaksAtTheNextOpening() {
    var memory = GuideMemory()
    let edit = { (snapshot: inout GuideSnapshot) in
      snapshot.dueRituals = [.init(kind: .dailyPlanning, trigger: at(0, 9), expiryHours: 4)]
      snapshot.deadlinesPassed = [.init(task: task("a"), due: at(0, 8))]
    }
    let first = engine().decide(snapshot(at(0, 10), edit), memory: &memory, now: at(0, 10))
    #expect(first?.trigger == .overdue)
    // Same opening, after an action: no second unprompted bubble.
    #expect(engine().decide(snapshot(at(0, 10), edit), memory: &memory, now: at(0, 10, 1)) == nil)
    let next = engine().decide(snapshot(at(0, 11), edit), memory: &memory, now: at(0, 11))
    #expect(next?.trigger == .ritualDue)
  }

  @Test func onlyHeadsUpsSpeakDuringATakeover() {
    var memory = GuideMemory()
    let busy = snapshot(at(0, 10)) {
      fullInbox(&$0)
      $0.commitmentInProgress = true
    }
    #expect(engine().decide(busy, memory: &memory, now: at(0, 10)) == nil)
    var withNext = busy
    withNext.nextCommitment = .init(id: "e2", title: "Review", takeover: at(0, 10, 5))
    #expect(engine().decide(withNext, memory: &memory, now: at(0, 10))?.trigger == .headsUp)
  }

  @Test func completionsSpeakEveryTenMinutesExceptOnMilestones() {
    var memory = GuideMemory()
    let start = at(0, 10)
    func complete(_ now: Date, doneToday: Int) -> GuideBubble? {
      engine().decide(
        snapshot(start) { $0.doneToday = doneToday }, events: [done()], memory: &memory, now: now)
    }
    #expect(complete(start, doneToday: 1)?.trigger == .taskCompleted)
    #expect(complete(at(0, 10, 9, 59), doneToday: 2) == nil)
    #expect(complete(at(0, 10, 9, 59), doneToday: 3)?.trigger == .taskCompleted)
    #expect(complete(at(0, 10, 19, 58), doneToday: 4) == nil)
    #expect(complete(at(0, 10, 19, 59), doneToday: 4)?.trigger == .taskCompleted)
  }

  @Test func quietModeOnlyReactsToCompletions() {
    var memory = GuideMemory()
    let full = snapshot(at(0, 10), fullInbox)
    #expect(engine(.quiet).decide(full, memory: &memory, now: at(0, 10)) == nil)
    #expect(
      engine(.quiet).decide(full, events: [done()], memory: &memory, now: at(0, 10))?.trigger
        == .taskCompleted)
  }

  @Test func linesComeAtRandomFromBothPoolsWithoutRepeatsForAWeek() throws {
    func line(_ id: String, _ text: String) -> GuideLine {
      try! JSONDecoder().decode(
        GuideLine.self, from: Data(#"{"id": "\#(id)", "mood": "smug", "text": "\#(text)"}"#.utf8))
    }
    var pack = tsunneko
    pack.lines = [.inboxGrowing: [line("own", "Clarify."), line("old", "{days} days old.")]]
    let both: GuideLines = [.inboxGrowing: [line("generic", "Clarify, I said.")]]
    var firsts = Set<String>()
    for seed in 0..<20 {
      var random = Seeded(state: UInt64(seed))
      var memory = GuideMemory()
      let engine = GuideEngine(pack: pack, generic: both, calendar: calendar)
      // The inbox speaks once a day; {days} is never filled, so "old" never shows.
      let lines = (0..<4).compactMap { day in
        engine.decide(
          snapshot(at(day, 10), fullInbox), memory: &memory, now: at(day, 10), using: &random)?
          .lineID
      }
      #expect(Set(lines.prefix(2)) == ["own", "generic"], "seed \(seed): \(lines)")
      // Both were used this week, so the least recently used comes back.
      #expect(lines.suffix(2) == lines.prefix(2), "seed \(seed): \(lines)")
      firsts.insert(lines[0])
    }
    #expect(firsts == ["own", "generic"])
  }

  @Test func inboxWaitsFourHoursAndFiveMoreItemsOnTheSameDay() {
    var memory = GuideMemory()
    func open(_ now: Date, count: Int) -> GuideTrigger? {
      engine().decide(snapshot(now) { $0.inboxCount = count }, memory: &memory, now: now)?.trigger
    }
    #expect(open(at(0, 9), count: 10) == .inboxGrowing)
    #expect(open(at(0, 12, 59), count: 20) == nil)
    #expect(open(at(0, 13), count: 14) == nil)
    #expect(open(at(0, 13, 1), count: 15) == .inboxGrowing)
    #expect(open(at(1, 9), count: 15) == .inboxGrowing)
  }

  @Test func aLimitSpeaksAgainTheSameDayOnlyWhenTheCountRises() {
    var memory = GuideMemory()
    func open(_ now: Date, count: Int) -> GuideBubble? {
      engine().decide(
        snapshot(now) { $0.limitWarnings = [.activeProjects(kind: .work, count: count, limit: 5)] },
        memory: &memory, now: now)
    }
    #expect(open(at(0, 10), count: 6)?.trigger == .overLimit)
    #expect(open(at(0, 11), count: 6) == nil)
    #expect(open(at(0, 12), count: 7)?.trigger == .overLimit)
    #expect(open(at(1, 10), count: 7)?.trigger == .overLimit)
  }

  @Test func aWeekWithNoCapacityWarnsWithoutANumber() {
    var memory = GuideMemory()
    let empty = snapshot(at(0, 10)) {
      $0.limitWarnings = [.plannedHours(load: .infinity, limit: 1)]
      $0.capacityLoad = .infinity
    }
    let bubble = engine().decide(empty, memory: &memory, now: at(0, 10))
    #expect(bubble?.trigger == .overLimit)
    #expect(bubble?.text.contains("{") == false)
    #expect(bubble?.text.contains("%") == false)
    #expect(engine().decide(empty, memory: &memory, now: at(0, 11)) == nil)
  }

  @Test func aRitualNudgesOnceMoreAtHalfItsExpiry() {
    var memory = GuideMemory()
    let ritual = GuideSnapshot.DueRitual(kind: .weeklyReview, trigger: at(4, 15), expiryHours: 48)
    func open(_ now: Date) -> GuideTrigger? {
      engine().decide(snapshot(now) { $0.dueRituals = [ritual] }, memory: &memory, now: now)?
        .trigger
    }
    #expect(open(at(4, 15)) == .ritualDue)
    #expect(open(at(5, 14, 59)) == nil)
    #expect(open(at(5, 15)) == .ritualDue)
    #expect(open(at(6, 10)) == nil)
  }

  @Test func theRitualWindowBeingOpenSilencesThatRitual() {
    var memory = GuideMemory()
    let open = snapshot(at(0, 9, 5)) {
      $0.dueRituals = [.init(kind: .dailyPlanning, trigger: at(0, 9), expiryHours: 4)]
      $0.openScreen = .ritual(.dailyPlanning)
    }
    #expect(engine().decide(open, memory: &memory, now: at(0, 9, 5)) == nil)
  }

  @Test func notTodayMutesATriggerUntilTheGivenTime() {
    var memory = GuideMemory()
    memory.mute(.inboxGrowing, until: at(1, 0))
    #expect(engine().decide(snapshot(at(0, 10), fullInbox), memory: &memory, now: at(0, 10)) == nil)
    #expect(
      engine().decide(snapshot(at(1, 10), fullInbox), memory: &memory, now: at(1, 10))?.trigger
        == .inboxGrowing)
  }

  @Test func normalStopsAtSixAnHourAndChattyAllowsMore() {
    for (chattiness, expected) in [(GuideChattiness.normal, 6), (.chatty, 7)] {
      var memory = GuideMemory()
      var spoken = 0
      for index in 0..<7 {
        let now = at(0, 10, index * 5)
        let overdue = snapshot(now) {
          $0.deadlinesPassed = [.init(task: task("t\(index)"), due: at(0, 8))]
        }
        if engine(chattiness).decide(overdue, memory: &memory, now: now) != nil { spoken += 1 }
      }
      #expect(spoken == expected, "\(chattiness)")
    }
  }

  @Test func idleCountsFromTheStartOfWorkNotFromLastNight() {
    let memory = GuideMemory()
    func open(_ now: Date) -> GuideEngine.Candidate? {
      let lazy = snapshot(now) { $0.lastActivity = at(-1, 17) }
      return engine().candidates(lazy, events: [], memory: memory, now: now).first
    }
    #expect(open(at(0, 11, 59)) == nil)
    #expect(open(at(0, 12))?.values["hours"] == "3")
  }

  @Test func workProjectsDoNotStarveOutsideWorkHours() {
    var memory = GuideMemory()
    let project = GuideSnapshot.Starving(
      projectID: UUID(), name: "Launch", isWork: true, unseenDays: 4, share: 0.2)
    let evening = snapshot(at(0, 20)) {
      $0.starving = [project]
      $0.doneToday = 1
    }
    #expect(engine().decide(evening, memory: &memory, now: at(0, 20))?.trigger == .endOfDay)
  }

  @Test func endOfDayStaysQuietWhenShutdownAlreadySpoke() {
    var memory = GuideMemory()
    let shutdown = snapshot(at(0, 17, 30)) {
      $0.dueRituals = [.init(kind: .shutdown, trigger: at(0, 17, 30), expiryHours: 4)]
    }
    #expect(engine().decide(shutdown, memory: &memory, now: at(0, 17, 30))?.trigger == .ritualDue)
    let later = snapshot(at(0, 19)) { $0.doneToday = 2 }
    #expect(engine().decide(later, memory: &memory, now: at(0, 19)) == nil)
  }
}

/// An engine whose only lines are one plain line per event, so these tests check when the guide
/// speaks, not what the packs say.
private func plain(_ chattiness: GuideChattiness = .normal) -> GuideEngine {
  let lines = GuideLines(
    uniqueKeysWithValues: GuideTrigger.allCases.map { trigger in
      let json = #"{"id": "plain.\#(trigger.rawValue)", "mood": "smug", "text": "Hm."}"#
      return (trigger, [try! JSONDecoder().decode(GuideLine.self, from: Data(json.utf8))])
    })
  var pack = tsunneko
  pack.lines = [:]
  var settings = GuideSettings()
  settings.chattiness = chattiness
  return GuideEngine(pack: pack, generic: lines, settings: settings, calendar: calendar)
}

@Suite struct GuideReactionTests {
  private func speak(
    _ engine: GuideEngine, _ now: Date, _ events: [GuideEvent] = [], memory: inout GuideMemory,
    _ edit: (inout GuideSnapshot) -> Void = { _ in }
  ) -> GuideTrigger? {
    engine.decide(snapshot(now, edit), events: events, memory: &memory, now: now)?.trigger
  }

  @Test func aDoneThatReachesAMilestoneSpeaksOnceAndHoldsOffTheNextRemark() {
    var memory = GuideMemory()
    let hundred = { (snapshot: inout GuideSnapshot) in
      snapshot.doneToday = 1
      snapshot.stats.doneTotal = 100
      snapshot.stats.streakDays = 10
    }
    // The total outranks the streak that the same Done also reaches.
    var bubble = plain().decide(
      snapshot(at(0, 10), hundred), events: [done()], memory: &memory, now: at(0, 10))
    #expect(bubble?.trigger == .statsMilestone)
    // Nothing for the streak, which the Done a minute later still holds at 10, until 10 minutes pass.
    bubble = plain().decide(
      snapshot(at(0, 10), hundred), events: [done()], memory: &memory, now: at(0, 10, 1))
    #expect(bubble == nil)
    // 101 is no milestone; the plain remark returns after the 10 minutes the milestone held off.
    let after = { (snapshot: inout GuideSnapshot) in
      snapshot.doneToday = 2
      snapshot.stats.doneTotal = 101
    }
    #expect(
      speak(plain(), at(0, 10, 9, 59), [done()], memory: &memory, after) == nil)
    #expect(speak(plain(), at(0, 10, 10), [done()], memory: &memory, after) == .taskCompleted)
  }

  @Test func theStreakMilestoneComesWhenNoTotalIsReached() {
    var memory = GuideMemory()
    #expect(
      speak(plain(), at(0, 10), [done()], memory: &memory) {
        $0.doneToday = 1
        $0.stats.doneTotal = 99
        $0.stats.streakDays = 5
      } == .statsMilestone)
    var other = GuideMemory()
    // A streak of 4 is not a milestone.
    #expect(
      speak(plain(), at(0, 10), [done()], memory: &other) {
        $0.doneToday = 1
        $0.stats.streakDays = 4
      } == .taskCompleted)
  }

  @Test func recordsNeedEnoughDoneAndSpeakOnceADay() {
    var memory = GuideMemory()
    func record(_ now: Date, today: Int, week: Int) -> GuideTrigger? {
      speak(plain(), now, [done()], memory: &memory) {
        $0.doneToday = today
        $0.doneThisWeek = week
        $0.stats.bestDayBefore = 4
        $0.stats.bestWeekBefore = 9
      }
    }
    // 4 equals the best day; 5 beats it. A week of 9 equals the best; 10 beats it.
    #expect(record(at(0, 10), today: 4, week: 9) == .taskCompleted)
    #expect(record(at(0, 11), today: 5, week: 9) == .statsMilestone)
    #expect(record(at(0, 12), today: 6, week: 10) == .statsMilestone)
    #expect(record(at(0, 13), today: 7, week: 11) == .taskCompleted)
    #expect(record(at(1, 10), today: 5, week: 11) == .statsMilestone)
  }

  /// A total or streak that already spoke does not hide a record the same Done sets.
  @Test func aMilestoneThatAlreadySpokeLeavesTheRecordsTheirTurn() {
    var memory = GuideMemory()
    let reached = { (snapshot: inout GuideSnapshot) in
      snapshot.doneToday = 1
      snapshot.stats.doneTotal = 100
      snapshot.stats.streakDays = 10
    }
    #expect(speak(plain(), at(0, 10), [done()], memory: &memory, reached) == .statsMilestone)
    // The next day, still at 100 total and a streak of 10, a fifth Done beats the best day of 4.
    let record = { (snapshot: inout GuideSnapshot) in
      reached(&snapshot)
      snapshot.doneToday = 5
      snapshot.stats.bestDayBefore = 4
    }
    #expect(speak(plain(), at(1, 10), [done()], memory: &memory, record) == .statsMilestone)

    // The same for a streak of 5 that spoke yesterday, with no total milestone.
    var streak = GuideMemory()
    let five = { (snapshot: inout GuideSnapshot) in
      snapshot.doneToday = 1
      snapshot.stats.doneTotal = 99
      snapshot.stats.streakDays = 5
    }
    #expect(speak(plain(), at(0, 10), [done()], memory: &streak, five) == .statsMilestone)
    let weekRecord = { (snapshot: inout GuideSnapshot) in
      five(&snapshot)
      snapshot.doneThisWeek = 10
      snapshot.stats.bestWeekBefore = 9
    }
    #expect(speak(plain(), at(1, 10), [done()], memory: &streak, weekRecord) == .statsMilestone)
  }

  @Test func quietKeepsTheDoneRemarksAndDropsTheOtherReactions() {
    var memory = GuideMemory()
    let milestone = { (snapshot: inout GuideSnapshot) in
      snapshot.doneToday = 1
      snapshot.stats.doneTotal = 10
    }
    #expect(
      speak(plain(.quiet), at(0, 10), [done()], memory: &memory, milestone) == .statsMilestone)
    let others: [GuideEvent] = [
      .achievementUnlocked(id: "a", name: "A"), .ritualFinished(.shutdown, skipped: false),
      .goalCheckedIn(name: "G", rating: .slow), .swapped(projectID: "p", name: "P"),
      .dropped(task("t"), createdAt: at(-30, 9)),
    ]
    for event in others {
      #expect(speak(plain(.quiet), at(0, 10), [event], memory: &memory) == nil, "\(event)")
      #expect(speak(plain(), at(0, 10), [event], memory: &memory) != nil, "\(event)")
    }
  }

  @Test func anAchievementSpeaksOncePerId() {
    var memory = GuideMemory()
    let unlocked = { (id: String) in GuideEvent.achievementUnlocked(id: id, name: "Early Bird") }
    #expect(speak(plain(), at(0, 10), [unlocked("early")], memory: &memory) == .achievementUnlocked)
    #expect(speak(plain(), at(0, 11), [unlocked("early")], memory: &memory) == nil)
    #expect(speak(plain(), at(0, 12), [unlocked("late")], memory: &memory) == .achievementUnlocked)
  }

  private func unlock(_ id: String, adoration: Bool = false) -> GuideEvent {
    .achievementUnlocked(id: id, name: "Badge \(id)", adoration: adoration)
  }

  private func queued(_ ids: [String], adoration: Bool = false, at date: Date) -> GuideMemory {
    var memory = GuideMemory()
    for id in ids {
      memory.queue(GuideAchievement(id: id, name: "Badge \(id)", adoration: adoration), at: date)
    }
    return memory
  }

  private func tags(_ bubble: GuideBubble?) -> Set<String>? {
    let lines = Array(tsunneko.lines.values.joined()) + Array(generic.values.joined())
    return bubble.flatMap { bubble in lines.first { $0.id == bubble.lineID }?.tags }
  }

  @Test func aBurstOfPraiseGivesOneSeveralLine() {
    var memory = GuideMemory()
    var random = Seeded(state: 1)
    let bubble = engine().decide(
      snapshot(at(0, 10)), events: [unlock("a"), unlock("b"), unlock("c")], memory: &memory,
      now: at(0, 10), using: &random)
    #expect(bubble?.trigger == .achievementUnlocked)
    #expect(tags(bubble) == ["several"])
    #expect(bubble?.text.contains("3") == true, "\(bubble?.text ?? "")")
    // The burst spoke once; nothing is left for the next opening.
    #expect(speak(engine(), at(0, 11), memory: &memory) == nil)
  }

  @Test func anAdorationInABurstSpeaksAloneAndCoversThePraise() {
    var memory = GuideMemory()
    let bubble = engine().decide(
      snapshot(at(0, 10)), events: [unlock("a"), unlock("year", adoration: true), unlock("c")],
      memory: &memory, now: at(0, 10))
    #expect(tags(bubble) == ["adoration"])
    #expect(bubble?.text.contains("Badge year") == true, "\(bubble?.text ?? "")")
    #expect(speak(engine(), at(0, 11), memory: &memory) == nil)
  }

  /// The app shows the badge a bubble names and keeps adoration up longer, so the bubble says
  /// which achievement its line is about and whether the line is an adoration.
  @Test func anAchievementBubbleNamesItsBadgeAndSaysWhetherItAdores() {
    var memory = GuideMemory()
    let adoring = engine().decide(
      snapshot(at(0, 10)), events: [unlock("a"), unlock("year", adoration: true)],
      memory: &memory, now: at(0, 10))
    #expect(adoring?.achievement == "year")
    #expect(adoring?.adoration == true)
    var praiseMemory = GuideMemory()
    let praise = engine().decide(
      snapshot(at(0, 10)), events: [unlock("b"), unlock("c")], memory: &praiseMemory,
      now: at(0, 10))
    #expect(praise?.achievement == "b")
    #expect(praise?.adoration == false)
    var doneMemory = GuideMemory()
    let done = engine().decide(
      snapshot(at(0, 10)) { $0.doneToday = 1 }, events: [done()], memory: &doneMemory,
      now: at(0, 10))
    #expect(done?.trigger == .taskCompleted)
    #expect(done?.achievement == nil)
  }

  @Test func threeAdorationsSpeakOneAMenuOpeningOldestFirst() {
    var memory = GuideMemory()
    for (minute, id) in ["first", "second", "third"].enumerated() {
      memory.queue(GuideAchievement(id: id, name: id, adoration: true), at: at(0, 9, minute))
    }
    func open(_ now: Date, opened: Date? = nil) -> String? {
      engine().decide(snapshot(opened ?? now), memory: &memory, now: now)?.text
    }
    #expect(open(at(0, 10))?.contains("first") == true)
    // A later action in the same opening doesn't bring the next one.
    #expect(open(at(0, 10, 5), opened: at(0, 10)) == nil)
    #expect(open(at(0, 11))?.contains("second") == true)
    #expect(open(at(0, 12))?.contains("third") == true)
    #expect(open(at(0, 13)) == nil)
  }

  @Test func praiseWaitsSevenDaysAndAdorationSixty() {
    let day = 86400.0
    let unlocked = at(0, 9)
    for (adoration, days) in [(false, 7.0), (true, 60.0)] {
      let memory = queued(["a"], adoration: adoration, at: unlocked)
      var before = memory
      var after = memory
      let justBefore = unlocked.addingTimeInterval(days * day - 60)
      let justAfter = unlocked.addingTimeInterval(days * day + 60)
      #expect(speak(engine(), justBefore, memory: &before) == .achievementUnlocked, "\(days)")
      #expect(speak(engine(), justAfter, memory: &after) == nil, "\(days)")
    }
  }

  @Test func atMostThreePraiseBubblesADayAndAdorationIsNotCounted() {
    var memory = GuideMemory()
    for hour in 10...12 {
      #expect(
        speak(engine(), at(0, hour), [unlock("p\(hour)")], memory: &memory)
          == .achievementUnlocked)
    }
    #expect(speak(engine(), at(0, 13), [unlock("p13")], memory: &memory) == nil)
    #expect(
      speak(engine(), at(0, 14), [unlock("love", adoration: true)], memory: &memory)
        == .achievementUnlocked)
    // The fourth praise was dropped, not kept for tomorrow; tomorrow's praise speaks.
    #expect(speak(engine(), at(1, 10), memory: &memory) == nil)
    #expect(speak(engine(), at(1, 11), [unlock("next")], memory: &memory) == .achievementUnlocked)
  }

  @Test func anAchievementOutranksAllButHeadsUpsAndWaitsDuringATakeover() {
    let meeting = { (snapshot: inout GuideSnapshot) in
      snapshot.nextCommitment = .init(id: "m", title: "Standup", takeover: at(0, 10, 10))
      snapshot.deadlinesPassed = [.init(task: task("a"), due: at(0, 8))]
      snapshot.doneToday = 3
    }
    var memory = GuideMemory()
    #expect(speak(plain(), at(0, 10), [done(), unlock("a")], memory: &memory, meeting) == .headsUp)
    // Later in the same opening, the unlock beats the Done and the overdue remark.
    let action = snapshot(at(0, 10)) {
      $0.deadlinesPassed = [.init(task: task("a"), due: at(0, 8))]
      $0.doneToday = 3
    }
    let bubble = plain().decide(action, events: [done("e")], memory: &memory, now: at(0, 10, 1))
    #expect(bubble?.trigger == .achievementUnlocked)

    var takeover = GuideMemory()
    let busy = { (snapshot: inout GuideSnapshot) in snapshot.commitmentInProgress = true }
    #expect(
      speak(plain(), at(0, 10), [done(), unlock("b")], memory: &takeover, busy) == .taskCompleted)
    #expect(speak(plain(), at(0, 11), memory: &takeover) == .achievementUnlocked)
  }

  @Test func unlocksStayQueuedOnQuietAndThroughASavedMemory() throws {
    var memory = GuideMemory()
    #expect(speak(plain(.quiet), at(0, 10), [unlock("a")], memory: &memory) == nil)
    var saved = try JSONDecoder().decode(
      GuideMemory.self, from: JSONEncoder().encode(memory))
    #expect(speak(plain(), at(0, 11), memory: &saved) == .achievementUnlocked)
    // A memory saved before the queue existed still loads.
    let old = try JSONDecoder().decode(GuideMemory.self, from: Data(#"{"bubbles": []}"#.utf8))
    #expect(old == GuideMemory())
  }

  @Test func anUnlockLeavesTheOpeningItsUnpromptedRemark() {
    var memory = queued(["a"], at: at(0, 10))
    let opening = snapshot(at(0, 10), fullInbox)
    #expect(
      plain().decide(opening, memory: &memory, now: at(0, 10))?.trigger == .achievementUnlocked)
    #expect(plain().decide(opening, memory: &memory, now: at(0, 10, 1))?.trigger == .inboxGrowing)
    #expect(plain().decide(opening, memory: &memory, now: at(0, 10, 2)) == nil)
  }

  /// Bubbles at 9:30 onwards, so `count` of Normal's 6 an hour are used at 10:20.
  private func busyHour(_ count: Int) -> GuideMemory {
    var memory = GuideMemory()
    memory.bubbles = (0..<count).map { at(0, 9, 30 + $0 * 10) }
    return memory
  }

  private func react(
    _ events: [GuideEvent], _ now: Date, memory: inout GuideMemory, action: String? = nil,
    shown: GuideBubble? = nil
  ) -> GuideBubble? {
    plain().decide(
      snapshot(now), events: events, memory: &memory, now: now, action: action, shown: shown)
  }

  private func swap(_ id: String, _ now: Date, memory: inout GuideMemory) -> GuideTrigger? {
    react([.swapped(projectID: id, name: "Garden")], now, memory: &memory)?.trigger
  }

  /// One Done that unlocks something gives one bubble that counts once, whichever speaks first:
  /// with 4 of 6 used this hour, one more reaction fits afterwards and a second doesn't.
  @Test func aDoneAndItsUnlockCountOnceInEitherOrder() {
    for doneFirst in [true, false] {
      var memory = busyHour(4)
      let now = at(0, 10, 20)
      let first = react(doneFirst ? [done()] : [unlock("a")], now, memory: &memory, action: "d1")
      #expect(first?.trigger == (doneFirst ? .taskCompleted : .achievementUnlocked))
      let second = react(
        doneFirst ? [unlock("a")] : [done()], now, memory: &memory, action: "d1", shown: first)
      #expect(
        second?.trigger == (doneFirst ? .achievementUnlocked : nil), "done first: \(doneFirst)")
      #expect(
        swap("p", at(0, 10, 21), memory: &memory) == .projectSwapped, "done first: \(doneFirst)")
      #expect(swap("q", at(0, 10, 22), memory: &memory) == nil, "done first: \(doneFirst)")
    }
  }

  /// An unlock from another action, or from no named action, while a Done is on screen is a
  /// second bubble: the Done keeps its place in the count.
  @Test func anUnrelatedUnlockLeavesAVisibleDoneCounted() {
    for other in ["other", nil] as [String?] {
      var memory = busyHour(4)
      let now = at(0, 10, 20)
      let shown = react([done()], now, memory: &memory, action: "d1")
      #expect(shown?.trigger == .taskCompleted)
      let unlocked = react([unlock("a")], now, memory: &memory, action: other, shown: shown)
      #expect(unlocked?.trigger == .achievementUnlocked, "\(other ?? "no action")")
      #expect(swap("p", at(0, 10, 21), memory: &memory) == nil, "\(other ?? "no action")")
    }
  }

  /// A Done that takes the hour's last slot: its own unlock still speaks in its place, and
  /// the hour stays full; another action's unlock has to wait.
  @Test func anUnlockReplacesItsDoneInTheHoursLastSlot() {
    for (action, expected) in [("d1", GuideTrigger.achievementUnlocked), ("other", nil)] {
      var memory = busyHour(5)
      let now = at(0, 10, 20)
      let shown = react([done()], now, memory: &memory, action: "d1")
      #expect(shown?.trigger == .taskCompleted)
      let unlocked = react([unlock("a")], now, memory: &memory, action: action, shown: shown)
      #expect(unlocked?.trigger == expected, "\(action)")
      #expect(swap("p", at(0, 10, 21), memory: &memory) == nil, "\(action)")
    }
  }

  @Test func aFinishedShutdownSilencesEndOfDayButASkippedOneDoesNot() {
    for (skipped, expected) in [(false, nil), (true, GuideTrigger.endOfDay)] {
      var memory = GuideMemory()
      let shutdown = GuideEvent.ritualFinished(.shutdown, skipped: skipped)
      #expect(speak(plain(), at(0, 17, 30), [shutdown], memory: &memory) == .ritualFinished)
      #expect(speak(plain(), at(0, 18), memory: &memory) == expected, "skipped \(skipped)")
    }
  }

  @Test func aGoalCheckInSpeaksOnceInHalfAnHour() {
    var memory = GuideMemory()
    let checkIn = GuideEvent.goalCheckedIn(name: "Run 10k", rating: .onTrack)
    #expect(speak(plain(), at(0, 10), [checkIn], memory: &memory) == .goalCheckedIn)
    #expect(speak(plain(), at(0, 10, 29), [checkIn], memory: &memory) == nil)
    #expect(speak(plain(), at(0, 10, 30), [checkIn], memory: &memory) == .goalCheckedIn)
  }

  @Test func clearingABigInboxSpeaksOnceADay() {
    var memory = GuideMemory()
    func clarify(_ now: Date, left: Int, opening: Bool = false) -> GuideTrigger? {
      speak(plain(), now, opening ? [] : [.clarified], memory: &memory) { $0.inboxCount = left }
    }
    // The peak is remembered from earlier openings: 4 is too small, 6 is enough.
    _ = clarify(at(0, 9), left: 4, opening: true)
    #expect(clarify(at(0, 9, 5), left: 0) == nil)
    _ = clarify(at(0, 10), left: 6, opening: true)
    #expect(clarify(at(0, 10, 5), left: 1) == nil)
    #expect(clarify(at(0, 10, 6), left: 0) == .inboxCleared)
    // The peak starts over once the inbox is empty.
    _ = clarify(at(0, 11), left: 5, opening: true)
    #expect(clarify(at(0, 11, 5), left: 0) == nil)
    #expect(memory.inboxPeak == nil)
  }

  @Test func aSwapSpeaksOncePerProjectADay() {
    var memory = GuideMemory()
    let swap = { (id: String) in GuideEvent.swapped(projectID: id, name: id) }
    #expect(speak(plain(), at(0, 10), [swap("a")], memory: &memory) == .projectSwapped)
    #expect(speak(plain(), at(0, 11), [swap("a")], memory: &memory) == nil)
    #expect(speak(plain(), at(0, 12), [swap("b")], memory: &memory) == .projectSwapped)
    #expect(speak(plain(), at(1, 10), [swap("a")], memory: &memory) == .projectSwapped)
  }

  @Test func onlyDroppingAnOldTaskSpeaksAndNotMoreThanOnceAnHour() {
    var memory = GuideMemory()
    func drop(_ now: Date, age: Int) -> GuideTrigger? {
      speak(
        plain(), now,
        [.dropped(task("t"), createdAt: now.addingTimeInterval(-Double(age) * 86400))],
        memory: &memory)
    }
    #expect(drop(at(0, 10), age: 13) == nil)
    #expect(drop(at(0, 10), age: 14) == .taskDropped)
    #expect(drop(at(0, 10, 59), age: 30) == nil)
    #expect(drop(at(0, 11), age: 30) == .taskDropped)
  }

  @Test func welcomeBackNeedsThreeDaysAwayAndComesOnceADayAfterHeadsUps() {
    var memory = GuideMemory()
    let away = { (days: Int) in { (snapshot: inout GuideSnapshot) in snapshot.daysAway = days } }
    #expect(speak(plain(), at(0, 10), memory: &memory, away(2)) == nil)
    // A heads-up wins the first opening; the welcome follows at the next one.
    #expect(
      speak(plain(), at(0, 10), memory: &memory) {
        $0.daysAway = 4
        $0.nextCommitment = .init(id: "e", title: "Standup", takeover: at(0, 10, 5))
      } == .headsUp)
    #expect(speak(plain(), at(0, 11), memory: &memory, away(4)) == .welcomeBack)
    #expect(speak(plain(), at(0, 12), memory: &memory, away(4)) == nil)
    #expect(speak(plain(), at(1, 10), memory: &memory, away(4)) == .welcomeBack)
  }

  @Test func weekRecapComesOncePerWeekOnAWorkDayWithSomethingToRecap() {
    var memory = GuideMemory()
    let stats = { (last: Int, before: Int) in
      { (snapshot: inout GuideSnapshot) in
        snapshot.stats.doneLastWeek = last
        snapshot.stats.doneWeekBeforeLast = before
      }
    }
    #expect(speak(plain(), at(0, 10), memory: &memory, stats(0, 0)) == nil)
    // Sunday has no work hours, so nothing is said until a work day.
    #expect(
      speak(plain(), at(-1, 10), memory: &memory) {
        $0.workHoursToday = nil
        $0.stats.doneLastWeek = 5
      } == nil)
    #expect(speak(plain(), at(0, 10), memory: &memory, stats(5, 0)) == .weekRecap)
    #expect(speak(plain(), at(1, 10), memory: &memory, stats(5, 0)) == nil)
    #expect(speak(plain(), at(7, 10), memory: &memory, stats(0, 4)) == .weekRecap)
    // A second empty week in a row stays quiet.
    #expect(speak(plain(), at(14, 10), memory: &memory, stats(0, 0)) == nil)
  }

  @Test func statsCountFromTheHistoryOfDoneMarks() {
    // Today is Tuesday 8 Dec. Work days Monday to Friday.
    let now = at(1, 12)
    let dates = [
      at(1, 9),  // Tue, this week
      at(0, 9), at(0, 10),  // Mon, this week
      at(-3, 9), at(-4, 9), at(-4, 10), at(-4, 11),  // last week: Fri, Thu x3
      at(-10, 9), at(-14, 9),  // the week before last: Sat and Mon
      at(-15, 9),  // Sunday of the week before that
    ]
    let stats = GuideStats(doneAt: dates, workDays: [2, 3, 4, 5, 6], now: now, calendar: calendar)
    #expect(stats.doneTotal == 10)
    #expect(stats.bestDayBefore == 3)
    #expect(stats.doneLastWeek == 4)
    #expect(stats.doneWeekBeforeLast == 2)
    #expect(stats.bestWeekBefore == 4)
    #expect(stats.bestWeekBeforeLast == 2)
    // Tue and Mon had Done; the weekend is skipped; Fri and Thu had Done; Wed did not.
    #expect(stats.streakDays == 4)

    // A holiday on Wednesday pauses the streak instead of ending it, as Stats streaks do.
    let holiday = calendar.startOfDay(for: at(-5, 9))
    let paused = GuideStats(
      doneAt: dates + [at(-6, 9)], workDays: [2, 3, 4, 5, 6], daysOff: [holiday], now: now,
      calendar: calendar)
    #expect(paused.streakDays == 5)
  }
}

@Suite struct GuidePackTests {
  /// Days off pause only the daily streaks, not the Weekly Review's, so each line must say whose
  /// streaks are safe and why.
  @Test func streaksSafeLinesNameDailyStreaksAndTheDaysOff() {
    for line in packs.flatMap({ $0.lines[.streaksSafe] ?? [] }) + (generic[.streaksSafe] ?? []) {
      let text = line.text.lowercased()
      #expect(text.contains("daily streak"), "\(line.id): \(line.text)")
      #expect(text.contains("days off") || text.contains("time off"), "\(line.id): \(line.text)")
    }
  }

  @Test func originalAnimalsCoverEverySharedOccasion() {
    let seasonal = Set(packs.filter { $0.theme == .seasonal }.map(\.id))
    let occasions = [
      "spring", "summer", "autumn", "winter", "newyear", "lunarnewyear", "valentine", "stpatrick",
      "easter", "halloween", "christmas", "diwali", "eid", "hanukkah", "birthday", "graduation",
    ]
    let animals = [
      "fox", "bunny", "penguin", "gecko", "hedgehog", "axolotl", "owl", "cockatiel", "crocodile",
      "turtle", "raccoon", "bee", "ladybug", "octopus", "pufferfish", "bat",
    ]
    let colourCats = [
      "red", "yellow", "green", "blue", "pink", "slate", "orange", "purple", "black", "white",
      "turquoise", "cocoa",
    ].map { "tsunneko-\($0)" }
    for animal in animals + colourCats {
      for occasion in occasions {
        #expect(seasonal.contains("\(animal)-\(occasion)"))
      }
    }
  }

  /// The Settings picker shows each guide's outfits in its own submenu, so every outfit needs
  /// exactly one guide, and a colour cat's outfits are not filed under Tsunneko.
  @Test func everySeasonalOutfitIsGroupedUnderItsGuide() throws {
    let groups = GuidePack.outfitsByGuide(packs)
    let grouped = groups.flatMap { $0.outfits.map(\.id) }
    #expect(grouped.sorted() == packs.filter { $0.theme == .seasonal }.map(\.id).sorted())
    let byGuide = Dictionary(uniqueKeysWithValues: groups.map { ($0.guide.id, $0.outfits) })
    #expect(byGuide["tsunneko"]?.contains { $0.id == "tsunneko-christmas" } == true)
    #expect(byGuide["tsunneko"]?.contains { $0.id == "tsunneko-red-christmas" } == false)
    #expect(byGuide["tsunneko-red"]?.count == 16)
    #expect(byGuide["fox"]?.allSatisfy { $0.name.hasPrefix("Kitsu · ") } == true)
    #expect(groups.first?.guide.id == "tsunneko")
    #expect(groups.allSatisfy { $0.guide.theme != .seasonal })
  }

  @Test func bundledPacksCanShip() throws {
    #expect(packs.map(\.id).contains("tsunneko"))
    #expect(GuidePack.problems(generic, prefix: "generic.").isEmpty)
    var ids = Set(generic.values.joined().map(\.id))
    for pack in packs {
      #expect(pack.problems.isEmpty, "\(pack.id): \(pack.problems)")
      for line in pack.lines.values.joined() {
        #expect(ids.insert(line.id).inserted, "line id \(line.id) is used twice")
      }
    }
  }

  /// Tsunneko has her own lines for a burst and for adoration; the shared pool has burst lines
  /// but no adoration, so every other guide adores in its own voice, falling back to its praise.
  @Test func achievementBurstsAndAdorationHaveTheirLines() {
    let several = GuideEngine.Candidate(
      trigger: .achievementUnlocked, key: "k", values: ["achievement": "A", "count": "3"],
      tags: ["several"])
    let adoration = GuideEngine.Candidate(
      trigger: .achievementUnlocked, key: "k", values: ["achievement": "A"], tags: ["adoration"])
    let tsunnekoLines = engine().eligible(tsunneko.lines, for: adoration)
    #expect(tsunnekoLines.filter { $0.tags == ["adoration"] }.count >= 2)
    #expect(
      engine().eligible(tsunneko.lines, for: several).filter { $0.tags == ["several"] }.count >= 2)
    #expect(!engine().eligible(generic, for: several).filter { $0.tags == ["several"] }.isEmpty)
    #expect(generic.values.joined().allSatisfy { !$0.tags.contains("adoration") })
    for pack in packs {
      var random = Seeded(state: 7)
      let line = engine(pack: pack).line(
        for: adoration, memory: GuideMemory(), now: at(0, 10), using: &random)
      #expect(line?.id.hasPrefix("\(pack.id).") == true, "\(pack.id): \(line?.id ?? "none")")
    }
  }

  /// The app's asset catalog has every mascot's full-body image and all six moods.
  @Test func everyMascotHasItsArtInTheApp() throws {
    let catalog = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("App/TaskPriority/Assets.xcassets")
    for pack in packs {
      for name in ([nil] + GuideMood.allCases).map(pack.image) {
        let set = catalog.appendingPathComponent("\(name).imageset")
        let png = set.appendingPathComponent("\(name).png")
        #expect(FileManager.default.fileExists(atPath: png.path), "\(pack.id) has no \(name).png")
      }
    }
  }

  /// A filled-in value that contains a placeholder's name stays as it is.
  @Test func placeholdersFillInOnePass() throws {
    let json = #"{"id": "t.1", "mood": "smug", "text": "{task} before {event}."}"#
    let line = try JSONDecoder().decode(GuideLine.self, from: Data(json.utf8))
    // Each value names the other placeholder, so filling one after the other goes wrong in
    // either order.
    let values = ["task": "Plan {event}", "event": "{task} review"]
    #expect(line.filled(with: values) == "Plan {event} before {task} review.")
    #expect(line.filled(with: ["event": "lunch"]) == "{task} before lunch.")
  }

  @Test func problemsNameWhatIsWrong() throws {
    var pack = tsunneko
    pack.lines[.freeGap] = []
    pack.lines[.idle]![0].text = "Stop {ignoring} me"
    pack.lines[.idle]![1].text = "Broken {task"
    pack.lines[.idle]![2].when = ["milestone"]
    pack.lines[.idle]![3].id = "generic.idle.smaller"
    pack.lines[.endOfDay]![0].id = "tsunneko.idle.lifestyle"
    #expect(
      Set(pack.problems) == [
        "freeGap has no lines",
        "tsunneko.idle.staring uses {ignoring}, which idle never fills",
        "tsunneko.idle.snoozed has an unclosed brace",
        "tsunneko.idle.forgot waits for tag \"milestone\", which idle never sets",
        "line id generic.idle.smaller does not start with \"tsunneko.\"",
        "line id tsunneko.idle.lifestyle is used twice",
      ])
  }
}

/// Work-hours remarks (week recap, idle, end of day) on a work day, a holiday and a day of
/// calendar time off, with the clock fixed and the snapshot built as the app builds it.
@Suite struct GuideWorkHoursTests {
  enum Day { case normal, holiday, timeOff }

  /// Monday to Friday, 9:00 to 17:30.
  func context(_ day: Day, now: Date) -> EngineContext {
    let monday = calendar.startOfDay(for: now)
    let event = CalendarEvent(
      key: OccurrenceKey(externalIdentifier: "off", occurrenceDate: monday), title: "Away",
      calendarID: "personal", start: monday,
      end: calendar.date(byAdding: .day, value: 1, to: monday)!, isAllDay: true)
    return EngineContext(
      now: now, calendar: calendar,
      workHours: [
        .weekly(weekdays: [2, 3, 4, 5, 6], startMinute: 9 * 60, endMinute: 17 * 60 + 30)
      ],
      holidays: day == .holiday ? [Holiday(day: monday)] : [],
      events: day == .timeOff ? [event] : [],
      classifications: day == .timeOff ? ["off": .timeOff] : [:])
  }

  func decide(_ day: Day, at now: Date, _ edit: (inout GuideSnapshot) -> Void = { _ in })
    -> GuideTrigger?
  {
    var snapshot = GuideSnapshot(menuOpenedAt: now)
    snapshot.applyWorkHours(
      context(day, now: now), workDays: [2, 3, 4, 5, 6], startMinute: 9 * 60,
      endMinute: 17 * 60 + 30)
    edit(&snapshot)
    var memory = GuideMemory()
    return plain().decide(snapshot, events: [], memory: &memory, now: now)?.trigger
  }

  @Test(arguments: [Day.holiday, .timeOff])
  func aDayOffHasNoWorkHoursAndNoWorkRemarks(_ day: Day) {
    var snapshot = GuideSnapshot(menuOpenedAt: at(0, 13))
    snapshot.applyWorkHours(
      context(day, now: at(0, 13)), workDays: [2, 3, 4, 5, 6], startMinute: 9 * 60,
      endMinute: 17 * 60 + 30)
    #expect(snapshot.workHoursToday == nil)
    #expect(!snapshot.isWorkTime)
    // The first opening of the week, after a week with Done: no recap.
    #expect(decide(day, at: at(0, 10)) { $0.stats.doneLastWeek = 5 } == nil)
    // Four hours into what would be work hours with nothing done: no idle nudge.
    #expect(decide(day, at: at(0, 13)) == nil)
    // After work hours would end: no end-of-day remark.
    #expect(decide(day, at: at(0, 18)) == nil)
  }

  @Test func aNormalWorkDayHasWorkHoursAndEachWorkRemark() {
    var snapshot = GuideSnapshot(menuOpenedAt: at(0, 13))
    snapshot.applyWorkHours(
      context(.normal, now: at(0, 13)), workDays: [2, 3, 4, 5, 6], startMinute: 9 * 60,
      endMinute: 17 * 60 + 30)
    #expect(snapshot.workHoursToday == DateInterval(start: at(0, 9), end: at(0, 17, 30)))
    #expect(snapshot.isWorkTime)
    #expect(decide(.normal, at: at(0, 10)) { $0.stats.doneLastWeek = 5 } == .weekRecap)
    #expect(decide(.normal, at: at(0, 13)) == .idle)
    #expect(decide(.normal, at: at(0, 18)) == .endOfDay)
  }
}

/// On the day the clocks go forward, work hours are their clock times.
@Test func workHoursKeepClockTimesOnADaylightSavingDay() {
  var newYork = Calendar(identifier: .gregorian)
  newYork.timeZone = TimeZone(identifier: "America/New_York")!
  func clock(_ hour: Int, _ minute: Int = 0) -> Date {
    newYork.date(from: DateComponents(year: 2027, month: 3, day: 14, hour: hour, minute: minute))!
  }
  // Sunday 14 Mar 2027: New York goes from 2:00 to 3:00.
  let context = EngineContext(
    now: clock(10), calendar: newYork,
    workHours: [.weekly(weekdays: [1], startMinute: 9 * 60, endMinute: 17 * 60 + 30)])
  var snapshot = GuideSnapshot(menuOpenedAt: clock(10))
  snapshot.applyWorkHours(context, workDays: [1], startMinute: 9 * 60, endMinute: 17 * 60 + 30)
  #expect(snapshot.workHoursToday == DateInterval(start: clock(9), end: clock(17, 30)))
}

/// The "streaks are safe" remark on the last work day before days off, with the clock frozen at
/// 10:00 in Madrid as `TP_NOW` freezes the app's, and the snapshot built as the app builds it from
/// the Stats streak rules.
@Suite struct GuideStreaksSafeTests {
  static let madrid: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
    calendar.firstWeekday = 2
    return calendar
  }()

  /// 10:00 in Madrid on `day` December 2026. 7 December is a Monday.
  static func december(_ day: Int, _ hour: Int = 10) -> Date {
    madrid.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
  }

  /// What is off besides weekends: stored holidays (full or half) and all-day calendar time off.
  struct Off {
    var holidays: [Int] = []
    var halfHolidays: [Int] = []
    var timeOff: [Int] = []
  }

  /// Monday to Friday, 9:00 to 17:30, at `now`.
  static func context(_ off: Off, now: Date) -> EngineContext {
    let day = { (day: Int) in madrid.startOfDay(for: december(day)) }
    let events = off.timeOff.map { number in
      CalendarEvent(
        key: OccurrenceKey(externalIdentifier: "off", occurrenceDate: day(number)),
        title: "Away", calendarID: "personal", start: day(number),
        end: day(number + 1), isAllDay: true)
    }
    return EngineContext(
      now: now, calendar: madrid,
      workHours: [
        .weekly(weekdays: [2, 3, 4, 5, 6], startMinute: 9 * 60, endMinute: 17 * 60 + 30)
      ],
      holidays: off.holidays.map { Holiday(day: day($0)) }
        + off.halfHolidays.map { Holiday(day: day($0), isHalf: true) },
      events: events, classifications: ["off": .timeOff])
  }

  /// Each streak computed by the Stats rules over the 3 days before `now`: kept every day for
  /// the kinds in `running`, never for the others.
  static func streaks(_ running: Set<StreakKind>, now: Date) -> [Streak] {
    let today = LocalDay(now, calendar: madrid)
    let days = Set((1...3).map { LocalDay(ordinal: today.ordinal - $0) })
    return StreakKind.allCases.map { kind in
      StreakEngine.compute(
        kind, kept: running.contains(kind) ? days : [], paused: [],
        calendar: StatsCalendar(firstWeekday: 2, yearStart: .newYear),
        dataStart: LocalDay(ordinal: today.ordinal - 3), today: today)
    }
  }

  static let allRituals = Set(Ritual.Kind.allCases)

  static func snapshot(
    at now: Date, off: Off = Off(), running: Set<StreakKind> = [.taskDone],
    rituals: Set<Ritual.Kind> = allRituals
  ) -> GuideSnapshot {
    var snapshot = GuideSnapshot(menuOpenedAt: now)
    let context = context(off, now: now)
    snapshot.applyWorkHours(
      context, workDays: [2, 3, 4, 5, 6], startMinute: 9 * 60, endMinute: 17 * 60 + 30)
    snapshot.applyStreaksPause(
      context, workDays: [2, 3, 4, 5, 6], streaks: streaks(running, now: now), rituals: rituals)
    return snapshot
  }

  static let engine = GuideEngine(
    pack: plain().pack, generic: plain().generic, calendar: madrid)

  static func speaks(_ snapshot: GuideSnapshot, memory: inout GuideMemory) -> GuideTrigger? {
    engine.decide(snapshot, memory: &memory, now: snapshot.menuOpenedAt)?.trigger
  }

  static func speaks(_ snapshot: GuideSnapshot) -> GuideTrigger? {
    var memory = GuideMemory()
    return speaks(snapshot, memory: &memory)
  }

  @Test func theLastWorkDayBeforeEachKindOfDaysOffSaysStreaksAreSafe() {
    // Friday 11 Dec, before the weekend.
    #expect(Self.speaks(Self.snapshot(at: Self.december(11))) == .streaksSafe)
    // Monday 7 Dec, before a holiday on Tuesday.
    #expect(
      Self.speaks(Self.snapshot(at: Self.december(7), off: Off(holidays: [8]))) == .streaksSafe)
    // Wednesday 9 Dec, before calendar time off on Thursday.
    #expect(
      Self.speaks(Self.snapshot(at: Self.december(9), off: Off(timeOff: [10]))) == .streaksSafe)
    // Monday 7 Dec when Settings makes Tuesday a day off.
    var snapshot = GuideSnapshot(menuOpenedAt: Self.december(7))
    snapshot.applyStreaksPause(
      Self.context(Off(), now: Self.december(7)), workDays: [2, 4, 5, 6],
      streaks: Self.streaks([.taskDone], now: Self.december(7)), rituals: Self.allRituals)
    #expect(Self.speaks(snapshot) == .streaksSafe)
  }

  @Test func ordinaryDaysAndDaysOffStayQuiet() {
    // Wednesday 9 Dec, with Thursday a work day.
    #expect(Self.speaks(Self.snapshot(at: Self.december(9))) == nil)
    // A half-day holiday tomorrow is a normal day for streaks.
    #expect(Self.speaks(Self.snapshot(at: Self.december(9), off: Off(halfHolidays: [10]))) == nil)
    // The days off themselves: Saturday before Sunday, a holiday and time off before more of it.
    #expect(Self.speaks(Self.snapshot(at: Self.december(12))) == nil)
    #expect(Self.speaks(Self.snapshot(at: Self.december(8), off: Off(holidays: [8, 9]))) == nil)
    #expect(Self.speaks(Self.snapshot(at: Self.december(10), off: Off(timeOff: [10, 11]))) == nil)
    // Time off on Friday makes Thursday the last work day, not Friday.
    #expect(Self.speaks(Self.snapshot(at: Self.december(11), off: Off(timeOff: [11]))) == nil)
    #expect(
      Self.speaks(Self.snapshot(at: Self.december(10), off: Off(timeOff: [11]))) == .streaksSafe)
  }

  @Test func itSpeaksOnceThatDay() {
    var memory = GuideMemory()
    #expect(Self.speaks(Self.snapshot(at: Self.december(11, 8)), memory: &memory) == .streaksSafe)
    // Later openings leave room for the day's other remarks (idle at noon, the goodbye at 18:00).
    #expect(Self.speaks(Self.snapshot(at: Self.december(11, 12)), memory: &memory) == .idle)
    #expect(Self.speaks(Self.snapshot(at: Self.december(11, 18)), memory: &memory) == .endOfDay)
    #expect(Self.speaks(Self.snapshot(at: Self.december(11, 20)), memory: &memory) == nil)
    // The next last work day speaks again.
    #expect(Self.speaks(Self.snapshot(at: Self.december(18, 8)), memory: &memory) == .streaksSafe)
  }

  @Test func itNeedsADailyStreakWithARunGoing() {
    let friday = Self.december(11)
    #expect(Self.speaks(Self.snapshot(at: friday, running: [])) == nil)
    // Days off don't pause the Weekly Review's streak, so it alone isn't enough.
    #expect(Self.speaks(Self.snapshot(at: friday, running: [.weeklyReview])) == nil)
    #expect(Self.speaks(Self.snapshot(at: friday, running: [.shutdown])) == .streaksSafe)
    #expect(Self.speaks(Self.snapshot(at: friday, running: [.dailyPlanning])) == .streaksSafe)
  }

  @Test func streaksOfRitualsTurnedOffInSettingsDontCount() {
    let friday = Self.december(11)
    var rituals = Self.allRituals
    rituals.remove(.dailyPlanning)
    #expect(
      Self.speaks(Self.snapshot(at: friday, running: [.dailyPlanning], rituals: rituals)) == nil)
    #expect(
      Self.speaks(
        Self.snapshot(at: friday, running: [.dailyPlanning, .shutdown], rituals: rituals))
        == .streaksSafe)
    // A task done is not a ritual, so it counts with every ritual off.
    #expect(
      Self.speaks(Self.snapshot(at: friday, running: [.taskDone], rituals: [])) == .streaksSafe)
  }

  @Test func missedItemsAndHeadsUpsComeFirstAndOtherRemarksAfter() {
    let opening = { (hour: Int, edit: (inout GuideSnapshot) -> Void) in
      var snapshot = Self.snapshot(at: Self.december(11, hour))
      edit(&snapshot)
      return snapshot
    }
    var memory = GuideMemory()
    let missed = GuideSnapshot.Deadline(task: task("a"), due: Self.december(10, 15))
    #expect(
      Self.speaks(opening(9) { $0.missedAppointments = [missed] }, memory: &memory) == .overdue)
    #expect(
      Self.speaks(
        opening(10) {
          $0.missedAppointments = [missed]
          $0.nextCommitment = .init(
            id: "e", title: "Standup", takeover: Self.december(11, 10) + 600)
        }, memory: &memory) == .headsUp)
    // Then it outranks a due ritual and a welcome back.
    let others = { (snapshot: inout GuideSnapshot) in
      snapshot.missedAppointments = [missed]
      snapshot.daysAway = 4
      snapshot.dueRituals = [
        .init(kind: .shutdown, trigger: Self.december(11, 11), expiryHours: 4)
      ]
    }
    #expect(Self.speaks(opening(11, others), memory: &memory) == .streaksSafe)
    #expect(Self.speaks(opening(12, others), memory: &memory) == .welcomeBack)
  }
}

/// Santiago's clocks go forward at midnight on 6 Sep 2026; a Done every day still counts as an
/// unbroken streak across it.
@Test func streakSpansAMidnightClockChange() {
  var santiago = Calendar(identifier: .gregorian)
  santiago.timeZone = TimeZone(identifier: "America/Santiago")!
  func noon(_ day: Int) -> Date {
    santiago.date(from: DateComponents(year: 2026, month: 9, day: day, hour: 12))!
  }
  let stats = GuideStats(
    doneAt: (1...10).map(noon), workDays: Set(1...7), now: noon(10).addingTimeInterval(3600),
    calendar: santiago)
  #expect(stats.streakDays == 10)
}
