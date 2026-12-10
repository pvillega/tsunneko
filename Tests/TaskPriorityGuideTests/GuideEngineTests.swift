import Foundation
import TaskPriorityCore
import Testing

@testable import TaskPriorityGuide

private let calendar: Calendar = {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: "UTC")!
  return calendar
}()

/// `day` 0 is Monday 7 Dec 2026, UTC.
private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
  calendar.date(
    from: DateComponents(
      year: 2026, month: 12, day: 7 + day, hour: hour, minute: minute, second: second))!
}

private let tsunneko = try! GuidePack.bundled().first { $0.id == "tsunneko" }!

private func engine(_ chattiness: GuideChattiness = .normal) -> GuideEngine {
  var settings = GuideSettings()
  settings.chattiness = chattiness
  return GuideEngine(pack: tsunneko, settings: settings, calendar: calendar)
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
  @Test func everySituationTheEngineProducesHasALine() {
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
      (.overLimit, "hours", { $0.limitWarnings = [.plannedHours(load: 1.2, limit: 1)] }),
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
    for (trigger, name, edit) in cases + rituals {
      var memory = GuideMemory()
      let bubble = engine().decide(snapshot(now, edit), memory: &memory, now: now)
      #expect(bubble?.trigger == trigger, "\(name)")
      #expect(bubble?.text.contains("{") == false, "\(name): \(bubble?.text ?? "")")
    }
    for doneToday in [0, 1, 3] {
      var memory = GuideMemory()
      let evening = at(0, 18)
      let bubble = engine().decide(
        snapshot(evening) { $0.doneToday = doneToday }, memory: &memory, now: evening)
      #expect(bubble?.trigger == .endOfDay, "end of day, \(doneToday) done")
      #expect(bubble?.text.contains("{") == false)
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
    let milestone = complete(at(0, 10, 9, 59), doneToday: 3)
    #expect(milestone?.lineID == "done.streak" || milestone?.lineID == "done.milestone")
    #expect(milestone?.text.hasPrefix("3 ") == true)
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

  @Test func linesRotateWithoutRepeatsForAWeekAndSkipLinesThatCannotBeFilled() {
    var memory = GuideMemory()
    var lines: [String] = []
    for day in 0..<6 {
      let now = at(day, 10)
      if let bubble = engine().decide(snapshot(now, fullInbox), memory: &memory, now: now) {
        lines.append(bubble.lineID)
      }
    }
    // inbox.oldest needs {days}, which only an old inbox fills, so 4 lines rotate.
    #expect(
      lines == [
        "inbox.collecting", "inbox.mess", "inbox.hoarding", "inbox.company", "inbox.collecting",
        "inbox.mess",
      ])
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
    #expect(open(at(0, 10), count: 6)?.text.hasPrefix("6 active work projects") == true)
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
    var memory = GuideMemory()
    func open(_ now: Date) -> GuideBubble? {
      engine().decide(snapshot(now) { $0.lastActivity = at(-1, 17) }, memory: &memory, now: now)
    }
    #expect(open(at(0, 11, 59)) == nil)
    #expect(open(at(0, 12))?.text.contains("for 3 hours") == true)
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

@Suite struct GuidePackTests {
  @Test func bundledPacksCanShip() throws {
    let packs = try GuidePack.bundled()
    #expect(packs.map(\.id).contains("tsunneko"))
    for pack in packs {
      #expect(pack.problems.isEmpty, "\(pack.id): \(pack.problems)")
    }
  }

  @Test func problemsNameWhatIsWrong() throws {
    var pack = tsunneko
    pack.art["sleepy"] = nil
    pack.lines[.freeGap] = Array(pack.lines[.freeGap]!.prefix(2))
    pack.lines[.idle]![0].text = "Stop {ignoring} me"
    pack.lines[.idle]![1].text = "Broken {task"
    pack.lines[.idle]![2].when = ["milestone"]
    pack.lines[.endOfDay]![0].id = "idle.smaller"
    #expect(
      Set(pack.problems) == [
        "art has no \"sleepy\" image",
        "freeGap has 2 lines; it needs at least 3",
        "idle.staring uses {ignoring}, which idle never fills",
        "idle.snoozed has an unclosed brace",
        "idle.forgot waits for tag \"milestone\", which idle never sets",
        "line id idle.smaller is used twice",
      ])
  }
}
