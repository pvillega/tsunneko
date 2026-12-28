import Foundation
import Testing

@testable import TaskPriorityCore

/// The badge rules from the "Independent achievement review" (revision 11), on hand-built logs.
@Suite struct AchievementTests {
  /// Madrid in winter.
  static let madrid = 3600
  let mondayWeeks = StatsCalendar(firstWeekday: 2, yearStart: .newYear)

  /// An instant written with its own offset, such as `2026-10-25T00:30:00+01:00`.
  static func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

  static func event(
    _ kind: AchievementEvent.Kind, _ time: String, offset: Int? = madrid, task: UUID? = nil,
    project: UUID? = nil, goal: UUID? = nil, evidence: String? = nil
  ) -> AchievementEvent {
    AchievementEvent(
      kind, evidence: evidence ?? "test:\(time)", at: at(time), utcOffset: offset, taskID: task,
      projectID: project, goalID: goal)
  }

  /// A completion with a known time and its own occurrence.
  static func done(_ task: UUID, _ time: String, occurrence: String? = "") -> AchievementEvent {
    event(.done(occurrence: occurrence, timeKnown: true), time, task: task)
  }

  static func ritual(_ kind: Ritual.Kind, _ time: String, offset: Int? = madrid)
    -> AchievementEvent
  {
    event(.ritualDone(kind), time, offset: offset)
  }

  func evaluate(_ events: [AchievementEvent], calendar: StatsCalendar? = nil)
    -> AchievementEvaluation
  {
    AchievementEvaluator(calendar: calendar ?? mondayWeeks).evaluate(events)
  }

  /// When each tier of `badge` was earned, by tier.
  func earned(_ badge: String, _ evaluation: AchievementEvaluation) -> [Int: Date] {
    Dictionary(
      uniqueKeysWithValues: evaluation.crossings.filter { $0.badgeID == badge }.map {
        ($0.tier, $0.at)
      })
  }

  func earnedOnce(_ badge: String, _ events: [AchievementEvent]) -> Date? {
    earned(badge, evaluate(events))[1]
  }

  /// Day `n` of November 2026 at `hour`, Madrid time.
  static func nov(_ n: Int, _ hour: Int = 9) -> String {
    String(format: "2026-11-%02dT%02d:00:00+01:00", n, hour)
  }

  // MARK: Catalogue

  @Test func theCatalogueHasTheLaunchBadgesAndMilestones() {
    let all = AchievementCatalog.all
    #expect(all.count == 38)
    #expect(all.filter { !$0.isHidden }.count == 23)
    #expect(all.filter(\.isHidden).count == 15)
    #expect(all.map(\.thresholds.count).reduce(0, +) == 76)
    let byGroup = Dictionary(grouping: all, by: \.group)
    let expected: [AchievementGroup: (badges: Int, milestones: Int)] = [
      .rituals: (6, 21), .tasks: (8, 22), .projects: (2, 4), .goals: (7, 14),
      .surprises: (7, 7), .cameos: (4, 4), .seasonal: (4, 4),
    ]
    for (group, counts) in expected {
      #expect(byGroup[group]?.count == counts.badges, "\(group)")
      #expect(byGroup[group]?.map(\.thresholds.count).reduce(0, +) == counts.milestones)
    }
    #expect(
      all.map(\.id) == [
        "first-light", "lights-out", "bookends", "sunday-best", "year-in-review", "full-house",
        "change-of-plan", "second-wind", "got-it", "seeing-double", "getting-things-done",
        "follow-through", "plot-twist", "inbox-zero", "back-in-orbit", "ship-it", "north-star",
        "dear-future-me", "honest-paws", "still-here", "closing-the-loop", "graceful-exit",
        "achieved", "russian-dolls", "time-capsule", "passing-the-torch", "the-cat-came-back",
        "make-a-wish", "black-cat", "leap-cat", "rascals-keep-pile", "kitsus-plan-b",
        "kames-long-swim", "yorus-night-shift", "hexs-necromancy", "noels-out-of-office",
        "kiras-small-print", "kokoros-secret-admirer",
      ])
    for badge in all {
      #expect(badge.id.range(of: "^[a-z0-9]+(-[a-z0-9]+)*$", options: .regularExpression) != nil)
      #expect(
        badge.thresholds == badge.thresholds.sorted()
          && Set(badge.thresholds).count
            == badge.thresholds.count
      )
      #expect(badge.rule == "\(badge.id)@1")
    }
  }

  @Test func ladderThresholdsAndFixedMascotsMatchTheReview() {
    let ladders: [String: [Int]] = [
      "first-light": [1, 10, 50, 150], "lights-out": [1, 10, 50, 150],
      "bookends": [3, 20, 60, 100], "sunday-best": [1, 4, 12, 26, 52],
      "year-in-review": [1, 3, 5], "second-wind": [1, 5, 20], "got-it": [1, 5, 20],
      "getting-things-done": [10, 50, 100, 250, 500, 1000, 2500, 5000],
      "inbox-zero": [1, 10, 50, 100], "ship-it": [1, 5, 20], "honest-paws": [1, 5, 15, 50],
      "still-here": [3, 12, 26], "achieved": [1, 3, 10],
    ]
    for badge in AchievementCatalog.all {
      #expect(badge.thresholds == ladders[badge.id] ?? [1], "\(badge.id)")
    }
    let mascots: [String: String] = [
      "first-light": "cockatiel", "bookends": "penguin", "year-in-review": "tsunneko",
      "getting-things-done": "ladybug", "follow-through": "bee", "plot-twist": "tsunneko-purple",
      "inbox-zero": "raccoon", "back-in-orbit": "axolotl", "ship-it": "tsunneko-turquoise",
      "graceful-exit": "tsunneko-white", "achieved": "tsunneko-yellow",
      "rascals-keep-pile": "raccoon", "kitsus-plan-b": "fox", "kames-long-swim": "turtle",
      "yorus-night-shift": "bat", "hexs-necromancy": "tsunneko-halloween",
      "noels-out-of-office": "tsunneko-christmas", "kiras-small-print": "tsunneko-newyear",
      "kokoros-secret-admirer": "tsunneko-valentine", "black-cat": "tsunneko-black",
    ]
    for (id, mascot) in mascots { #expect(AchievementCatalog.badge(id)?.mascot == mascot, "\(id)") }
  }

  @Test func aBurstReactsToTheSurpriseFirstThenTheHighestTier() {
    let at = Date()
    func crossing(_ id: String, _ tier: Int) -> AchievementCrossing {
      AchievementCrossing(
        badgeID: id, tier: tier, threshold: 1, at: at, utcOffset: nil, evidence: "")
    }
    let burst = [
      crossing("honest-paws", 1), crossing("sunday-best", 2), crossing("make-a-wish", 1),
    ]
    #expect(AchievementCatalog.leading(burst)?.badgeID == "make-a-wish")
    #expect(AchievementCatalog.leading(Array(burst.prefix(2)))?.badgeID == "sunday-best")
    // A higher tier leads a badge listed earlier in the catalogue.
    #expect(
      AchievementCatalog.leading([crossing("first-light", 1), crossing("honest-paws", 2)])?
        .badgeID == "honest-paws")
  }

  @Test func equalAwardsLeadByCatalogueOrderAndUnlistedBadgesComeLast() {
    let at = Date()
    func crossing(_ id: String, _ tier: Int = 1) -> AchievementCrossing {
      AchievementCrossing(
        badgeID: id, tier: tier, threshold: 1, at: at, utcOffset: nil, evidence: id)
    }
    // Same tier, neither hidden: the badge listed first in the catalogue leads.
    #expect(
      AchievementCatalog.leading([crossing("honest-paws"), crossing("first-light")])?.badgeID
        == "first-light")
    // A badge this build no longer lists is no surprise and comes after every listed one,
    // in either order.
    let listed = crossing("honest-paws")
    let retired = crossing("retired-badge")
    #expect(AchievementCatalog.leading([listed, retired])?.badgeID == "honest-paws")
    #expect(AchievementCatalog.leading([retired, listed])?.badgeID == "honest-paws")
    // Awards that rank the same keep the burst's order: the first one leads.
    #expect(
      AchievementCatalog.leading([crossing("retired-one"), crossing("retired-two")])?.badgeID
        == "retired-one")
  }

  // MARK: Getting Things Done

  @Test func aTierIsEarnedOnTheCompletionThatCrossesItAndKeptAfterAReopen() {
    let tasks = (0..<11).map { _ in UUID() }
    var events = (0..<10).map { Self.done(tasks[$0], Self.nov($0 + 1)) }
    events.append(Self.event(.reopened, Self.nov(12), task: tasks[9]))
    events.append(Self.done(tasks[10], Self.nov(13)))
    let result = evaluate(events)
    // Reaching ten again after the reopen gives no second award, and the date stays.
    #expect(result.crossings.filter { $0.badgeID == "getting-things-done" }.count == 1)
    #expect(earned("getting-things-done", result)[1] == Self.at(Self.nov(10)))
    #expect(result.progress["getting-things-done"] == 10)
    let reopened = evaluate(Array(events.prefix(11)))
    #expect(reopened.progress["getting-things-done"] == 9)
    #expect(earned("getting-things-done", reopened)[1] == Self.at(Self.nov(10)))
  }

  @Test func creditCancelledBeforeTheTenthCannotHelpEarnIt() {
    let tasks = (0..<11).map { _ in UUID() }
    var events = (0..<9).map { Self.done(tasks[$0], Self.nov($0 + 1)) }
    events.append(Self.event(.reopened, Self.nov(10), task: tasks[8]))
    events.append(Self.done(tasks[9], Self.nov(11)))
    #expect(earned("getting-things-done", evaluate(events)).isEmpty)
    events.append(Self.done(tasks[10], Self.nov(12)))
    #expect(earned("getting-things-done", evaluate(events))[1] == Self.at(Self.nov(12)))
  }

  @Test func retriesAndUnknownTimesDontCountButRoutineOccurrencesDo() {
    let routine = UUID()
    let task = UUID()
    let events = [
      // Two occurrences of one routine: two completions.
      Self.done(routine, Self.nov(1), occurrence: "2026-11-01T09:00:00Z"),
      Self.done(routine, Self.nov(2), occurrence: "2026-11-02T09:00:00Z"),
      // The same occurrence again without a reopen: a retry.
      Self.done(routine, Self.nov(3), occurrence: "2026-11-02T09:00:00Z"),
      // A sync time standing in for the completion time.
      Self.event(.done(occurrence: "", timeKnown: false), Self.nov(4), task: UUID()),
      // Legacy rows without an occurrence: an exact duplicate is a retry, a later one is not.
      Self.done(task, Self.nov(5), occurrence: nil),
      Self.done(task, Self.nov(5), occurrence: nil),
      Self.done(task, Self.nov(6), occurrence: nil),
    ]
    #expect(evaluate(events).progress["getting-things-done"] == 4)
  }

  @Test func aLateRecordMovesTheCrossingEarlierWhateverTheInputOrder() {
    let tasks = (0..<10).map { _ in UUID() }
    // Nine done on 2–10 November, and a Reminders completion from 1 November synced last.
    var events = (1..<10).map { Self.done(tasks[$0], Self.nov($0 + 1)) }
    #expect(earned("getting-things-done", evaluate(events)).isEmpty)
    events.append(Self.done(tasks[0], Self.nov(1)))
    #expect(earned("getting-things-done", evaluate(events))[1] == Self.at(Self.nov(10)))
    events.append(Self.done(UUID(), Self.nov(11)))
    events.insert(Self.done(UUID(), "2026-10-31T09:00:00+01:00"), at: 3)
    #expect(earned("getting-things-done", evaluate(events))[1] == Self.at(Self.nov(9)))
    #expect(earned("getting-things-done", evaluate(events.reversed()))[1] == Self.at(Self.nov(9)))
  }

  @Test func onlyACountedCloseOfTheSameOccurrenceMakesARetry() {
    let (routine, twin, legacy) = (UUID(), UUID(), UUID())
    let events = [
      // A sync time first, then the real completion of the same occurrence: that one counts.
      Self.event(.done(occurrence: "a", timeKnown: false), Self.nov(1), task: routine),
      Self.done(routine, Self.nov(2), occurrence: "a"),
      // Two occurrences closed at the same instant are two completions.
      Self.done(twin, Self.nov(3), occurrence: "b"),
      Self.done(twin, Self.nov(3), occurrence: "c"),
      // Legacy rows on two days, with nothing between them, are two completions.
      Self.done(legacy, Self.nov(4), occurrence: nil),
      Self.done(legacy, Self.nov(5), occurrence: nil),
    ]
    #expect(evaluate(events).progress["getting-things-done"] == 5)
  }

  @Test func aReopenUndoesTheLastCloseEvenWhenItWasADropOrAMerge() {
    let (dropped, merged) = (UUID(), UUID())
    let events = [
      Self.done(dropped, Self.nov(1)),
      Self.event(.dropped, Self.nov(2), task: dropped),
      Self.event(.reopened, Self.nov(3), task: dropped),
      Self.done(merged, Self.nov(4)),
      Self.event(.merged(into: UUID()), Self.nov(5), task: merged),
      Self.event(.reopened, Self.nov(6), task: merged),
    ]
    #expect(evaluate(events).progress["getting-things-done"] == 2)
  }

  // MARK: Tasks

  @Test func onlyMovesFromSomedayOrWaitingToNextCountAsBringingBack() {
    let task = UUID()
    func moved(_ from: TaskItem.Status, _ to: TaskItem.Status, _ time: String) -> AchievementEvent {
      Self.event(.statusChanged(from: from, to: to), time, task: task)
    }
    let notBack = evaluate([
      moved(.inbox, .next, Self.nov(1)), moved(.someday, .waiting, "2026-10-26T12:00:00+01:00"),
    ])
    #expect(notBack.progress["second-wind"] == 0 && notBack.progress["got-it"] == 0)
    #expect(earned("hexs-necromancy", notBack).isEmpty)
    // Out of Waiting is Got It, not a Someday revival.
    #expect(
      earnedOnce("hexs-necromancy", [moved(.waiting, .next, "2026-10-27T12:00:00+01:00")]) == nil)
    // Only a move from Next starts a Time Capsule's year.
    let year = "2026-11-02T09:00:00+01:00"
    for parked in [moved(.waiting, .someday, Self.nov(1)), moved(.next, .waiting, Self.nov(1))] {
      let early = AchievementEvent(
        parked.kind, evidence: "parked", at: Self.at("2025-11-01T09:00:00+01:00"),
        utcOffset: Self.madrid, taskID: task)
      #expect(earnedOnce("time-capsule", [early, moved(.someday, .next, year)]) == nil)
    }
    // A move or a merge at the same instant as the completion it should precede earns nothing.
    let keep = UUID()
    #expect(
      earnedOnce(
        "follow-through", [moved(.waiting, .next, Self.nov(3)), Self.done(task, Self.nov(3))])
        == nil)
    #expect(
      earnedOnce(
        "rascals-keep-pile",
        [
          Self.event(.statusChanged(from: .someday, to: .next), Self.nov(4), task: keep),
          Self.event(.merged(into: keep), Self.nov(4), task: UUID()),
        ]) == nil)
    // A into B and B into C at one instant isn't a chain.
    let (a, b, c) = (UUID(), UUID(), UUID())
    #expect(
      earnedOnce(
        "russian-dolls",
        [
          Self.event(.merged(into: b), Self.nov(5), task: a),
          Self.event(.merged(into: c), Self.nov(5), task: b),
        ]) == nil)
  }

  @Test func aTaskMergedIntoItselfStartsNoChain() {
    // A log row that merged B into itself is no third task merged into B.
    let (b, c) = (UUID(), UUID())
    let events = [
      Self.event(.merged(into: b), Self.nov(5), task: b),
      Self.event(.merged(into: c), Self.nov(6), task: b),
    ]
    #expect(earnedOnce("russian-dolls", events) == nil)
  }

  @Test func followThroughAndPlotTwistNeedTheMoveStrictlyBeforeTheCompletion() {
    let waited = UUID()
    let revived = UUID()
    let early = UUID()
    let events = [
      Self.done(early, Self.nov(1)),
      Self.event(.statusChanged(from: .someday, to: .next), Self.nov(1), task: early),
      Self.event(.statusChanged(from: .waiting, to: .next), Self.nov(2), task: waited),
      Self.event(.statusChanged(from: .someday, to: .next), Self.nov(3), task: revived),
      // At the same instant as its move: not strictly after.
      Self.done(revived, Self.nov(3)),
      Self.done(waited, Self.nov(4)),
    ]
    #expect(earnedOnce("follow-through", events) == Self.at(Self.nov(4)))
    #expect(earnedOnce("plot-twist", events) == nil)
    #expect(earnedOnce("plot-twist", events + [Self.done(early, Self.nov(5))]) == nil)
    let again =
      events + [
        Self.event(.reopened, Self.nov(5), task: revived), Self.done(revived, Self.nov(6)),
      ]
    #expect(earnedOnce("plot-twist", again) == Self.at(Self.nov(6)))
  }

  @Test func secondWindAndGotItCountDifferentTasks() {
    let tasks = (0..<5).map { _ in UUID() }
    var events = [
      Self.event(.statusChanged(from: .someday, to: .next), Self.nov(1), task: tasks[0])
    ]
    events.append(
      Self.event(.statusChanged(from: .someday, to: .next), Self.nov(2), task: tasks[0]))
    for (index, task) in tasks.enumerated() {
      events.append(
        Self.event(.statusChanged(from: .waiting, to: .next), Self.nov(index + 3), task: task))
    }
    // Next to Someday isn't a decision to bring something back.
    events.append(
      Self.event(.statusChanged(from: .next, to: .someday), Self.nov(9), task: tasks[1]))
    let result = evaluate(events)
    #expect(result.progress["second-wind"] == 1)
    #expect(earned("second-wind", result) == [1: Self.at(Self.nov(1))])
    #expect(earned("got-it", result) == [1: Self.at(Self.nov(3)), 2: Self.at(Self.nov(7))])
  }

  /// A into B, C into B, then B into C: A makes the chain, whichever merge into B is looked at
  /// first. Fresh ids each round, since the order of earlier merges must not matter.
  @Test func russianDollsFindsTheChainAmongSeveralMergesIntoTheTask() {
    for _ in 0..<20 {
      let (a, b, c) = (UUID(), UUID(), UUID())
      let events = [
        Self.event(.merged(into: b), Self.nov(1), task: a),
        Self.event(.merged(into: b), Self.nov(2), task: c),
        Self.event(.merged(into: c), Self.nov(3), task: b),
      ]
      #expect(earnedOnce("russian-dolls", events) == Self.at(Self.nov(3)))
    }
  }

  @Test func mergesEarnSeeingDoubleRussianDollsAndRascalOnlyForTheKeptTask() {
    let (a, b, c, kept) = (UUID(), UUID(), UUID(), UUID())
    let dolls = [
      Self.event(.merged(into: b), Self.nov(1), task: a),
      Self.event(.merged(into: c), Self.nov(2), task: b),
    ]
    #expect(earnedOnce("seeing-double", dolls) == Self.at(Self.nov(1)))
    #expect(earnedOnce("russian-dolls", dolls) == Self.at(Self.nov(2)))
    // Back into the first, or two merges into the same task: not three different tasks.
    #expect(
      earnedOnce(
        "russian-dolls",
        [dolls[0], Self.event(.merged(into: a), Self.nov(2), task: b)]) == nil)
    #expect(
      earnedOnce(
        "russian-dolls",
        [dolls[0], Self.event(.merged(into: b), Self.nov(2), task: c)]) == nil)

    let revived = Self.event(
      .statusChanged(from: .someday, to: .next), "2026-10-30T10:00:00+01:00", task: kept)
    let into = Self.event(.merged(into: kept), Self.nov(2), task: a)
    let away = Self.event(.merged(into: a), Self.nov(2), task: kept)
    #expect(earnedOnce("rascals-keep-pile", [revived, into]) == Self.at(Self.nov(2)))
    #expect(earnedOnce("rascals-keep-pile", [revived, away]) == nil)
    #expect(earnedOnce("hexs-necromancy", [revived]) == Self.at("2026-10-30T10:00:00+01:00"))
  }

  @Test func timeCapsuleNeedsAFullYearOfHours() {
    let task = UUID()
    let parked = Self.event(.statusChanged(from: .next, to: .someday), Self.nov(1), task: task)
    let year = Self.at(Self.nov(1)).addingTimeInterval(365 * 24 * 3600)
    func back(_ at: Date) -> AchievementEvent {
      AchievementEvent(
        .statusChanged(from: .someday, to: .next), evidence: "back", at: at, utcOffset: Self.madrid,
        taskID: task)
    }
    #expect(earnedOnce("time-capsule", [parked, back(year.addingTimeInterval(-1))]) == nil)
    #expect(earnedOnce("time-capsule", [parked, back(year)]) == year)
    // Another task's move proves nothing about this one.
    let other = Self.event(.statusChanged(from: .next, to: .someday), Self.nov(1), task: UUID())
    #expect(earnedOnce("time-capsule", [other, back(year)]) == nil)
  }

  @Test func hexCountsTheLocalDateAndNeedsARecordedOffset() {
    let task = UUID()
    func back(_ time: String, offset: Int? = Self.madrid) -> [AchievementEvent] {
      [Self.event(.statusChanged(from: .someday, to: .next), time, offset: offset, task: task)]
    }
    // 25 October 00:30 in Madrid is still 24 October in UTC.
    #expect(earnedOnce("hexs-necromancy", back("2026-10-25T00:30:00+01:00")) != nil)
    #expect(earnedOnce("hexs-necromancy", back("2026-10-24T23:59:00+01:00")) == nil)
    #expect(earnedOnce("hexs-necromancy", back("2026-10-31T23:59:00+01:00")) != nil)
    #expect(earnedOnce("hexs-necromancy", back("2026-11-01T00:00:00+01:00")) == nil)
    #expect(earnedOnce("hexs-necromancy", back("2026-10-28T12:00:00+01:00", offset: nil)) == nil)
  }

  @Test func inboxZeroCountsLocalDaysAndChangeOfPlanTheFirstSwap() {
    let events = [
      Self.event(.inboxCleared, Self.nov(1, 9)), Self.event(.inboxCleared, Self.nov(1, 18)),
      // 23:30 UTC on the 1st is the 2nd in Madrid.
      Self.event(.inboxCleared, "2026-11-01T23:30:00Z"),
      Self.event(.inboxCleared, Self.nov(3), offset: nil),
      Self.event(.swapped, Self.nov(4)), Self.event(.swapped, Self.nov(5)),
    ]
    let result = evaluate(events)
    #expect(result.progress["inbox-zero"] == 2)
    #expect(earned("inbox-zero", result) == [1: Self.at(Self.nov(1, 9))])
    #expect(earned("change-of-plan", result) == [1: Self.at(Self.nov(4))])
  }

  // MARK: Projects and goals

  @Test func shipItAchievedAndGracefulExitCountFirstTransitionsPerProjectOrGoal() {
    let projects = (0..<5).map { _ in UUID() }
    var events = projects.enumerated().map { index, project in
      Self.event(.projectStatus(to: .done), Self.nov(index + 1), project: project)
    }
    events.insert(
      Self.event(.projectStatus(to: .done), Self.nov(1, 10), project: projects[0]), at: 1)
    events.append(Self.event(.projectStatus(to: .someday), Self.nov(8), project: UUID()))
    let goal = UUID()
    let other = UUID()
    events += [
      Self.event(.goalStatus(to: .achieved), Self.nov(10), goal: goal),
      Self.event(.goalStatus(to: .active), Self.nov(11), goal: goal),
      Self.event(.goalStatus(to: .achieved), Self.nov(12), goal: goal),
      Self.event(.goalStatus(to: .dropped), Self.nov(13), goal: other),
      Self.event(.goalStatus(to: .dropped), Self.nov(14), goal: UUID()),
      Self.event(.projectRecovered, Self.nov(15), project: projects[0]),
    ]
    let result = evaluate(events)
    #expect(earned("ship-it", result) == [1: Self.at(Self.nov(1)), 2: Self.at(Self.nov(5))])
    #expect(result.progress["achieved"] == 1)
    #expect(earned("achieved", result) == [1: Self.at(Self.nov(10))])
    #expect(earned("graceful-exit", result) == [1: Self.at(Self.nov(13))])
    #expect(earned("back-in-orbit", result) == [1: Self.at(Self.nov(15))])
  }

  @Test func goalCreationEarnsNorthStarAndKiraOnlyWithAKnownLocalDate() {
    let events = [
      Self.event(.goalCreated, "2026-01-03T10:00:00+01:00", offset: nil, goal: UUID()),
      Self.event(.goalCreated, "2027-01-08T00:10:00+01:00", goal: UUID()),
      Self.event(.goalCreated, "2027-01-07T23:30:00+01:00", goal: UUID()),
    ]
    #expect(earnedOnce("north-star", events) == Self.at("2026-01-03T10:00:00+01:00"))
    #expect(earnedOnce("kiras-small-print", events) == Self.at("2027-01-07T23:30:00+01:00"))
    #expect(earnedOnce("kiras-small-print", Array(events.prefix(2))) == nil)
  }

  @Test func checkInsEarnTheGoalLadders() {
    let (a, b) = (UUID(), UUID())
    func checkIn(_ goal: UUID, _ time: String, note: Bool = false, offset: Int? = Self.madrid)
      -> AchievementEvent
    {
      Self.event(.checkIn(hasNote: note), time, offset: offset, goal: goal)
    }
    let events = [
      checkIn(a, "2026-11-02T09:00:00+01:00"), checkIn(a, "2026-11-02T18:00:00+01:00"),
      checkIn(b, "2026-11-03T09:00:00+01:00"), checkIn(a, "2026-11-09T09:00:00+01:00"),
      checkIn(b, "2026-11-10T09:00:00+01:00"), checkIn(b, "2026-11-17T09:00:00+01:00", note: true),
      checkIn(a, "2026-11-24T09:00:00+01:00", offset: nil),
    ]
    let result = evaluate(events)
    #expect(
      earned("honest-paws", result) == [
        1: Self.at("2026-11-02T09:00:00+01:00"),
        2: Self.at("2026-11-17T09:00:00+01:00"),
      ])
    // Goal b reached three weeks first; a's undated-offset week doesn't count.
    #expect(earned("still-here", result) == [1: Self.at("2026-11-17T09:00:00+01:00")])
    #expect(result.progress["still-here"] == 3)
    #expect(earned("dear-future-me", result) == [1: Self.at("2026-11-17T09:00:00+01:00")])
    #expect(earned("kames-long-swim", result).isEmpty)
    let later = Self.at("2026-11-02T09:00:00+01:00").addingTimeInterval(365 * 24 * 3600)
    let swim = AchievementEvent(
      .checkIn(hasNote: false), evidence: "swim", at: later, utcOffset: nil, goalID: a)
    #expect(earnedOnce("kames-long-swim", events + [swim]) == later)
    let otherGoal = AchievementEvent(
      .checkIn(hasNote: false), evidence: "x", at: later, utcOffset: nil, goalID: UUID())
    #expect(earnedOnce("kames-long-swim", events.prefix(2) + [otherGoal]) == nil)
  }

  @Test func passingTheTorchNeedsTheSameGoalOnBothSidesOfAnAnnualReview() {
    let (goal, other) = (UUID(), UUID())
    let before = Self.event(.checkIn(hasNote: false), Self.nov(1), goal: goal)
    let review = Self.ritual(.annualReview, Self.nov(2))
    let otherAfter = Self.event(.checkIn(hasNote: false), Self.nov(3), goal: other)
    let after = Self.event(.checkIn(hasNote: false), Self.nov(4), goal: goal)
    #expect(earnedOnce("passing-the-torch", [before, review, otherAfter]) == nil)
    #expect(
      earnedOnce("passing-the-torch", [before, review, otherAfter, after]) == Self.at(Self.nov(4)))
    #expect(
      earnedOnce("passing-the-torch", [before, after, Self.ritual(.annualReview, Self.nov(5))])
        == nil)
  }

  @Test func makeAWishAndKokoroReadTheLocalClockAndDate() {
    let goal = UUID()
    func checkIn(_ time: String, note: Bool = false, offset: Int? = Self.madrid)
      -> [AchievementEvent]
    {
      [Self.event(.checkIn(hasNote: note), time, offset: offset, goal: goal)]
    }
    #expect(earnedOnce("make-a-wish", checkIn("2026-11-02T11:11:59+01:00")) != nil)
    #expect(earnedOnce("make-a-wish", checkIn("2026-11-02T11:12:00+01:00")) == nil)
    #expect(earnedOnce("make-a-wish", checkIn("2026-11-02T11:10:59+01:00")) == nil)
    #expect(earnedOnce("make-a-wish", checkIn("2026-11-02T23:11:00+01:00")) == nil)
    #expect(earnedOnce("make-a-wish", checkIn("2026-11-02T11:11:00+01:00", offset: nil)) == nil)
    // 10:11 UTC is 11:11 in Madrid.
    #expect(earnedOnce("make-a-wish", checkIn("2026-11-02T10:11:00Z")) != nil)
    #expect(
      earnedOnce("kokoros-secret-admirer", checkIn("2027-02-08T00:05:00+01:00", note: true)) != nil)
    #expect(
      earnedOnce("kokoros-secret-admirer", checkIn("2027-02-14T23:59:00+01:00", note: true)) != nil)
    #expect(
      earnedOnce("kokoros-secret-admirer", checkIn("2027-02-15T00:00:00+01:00", note: true)) == nil)
    #expect(earnedOnce("kokoros-secret-admirer", checkIn("2027-02-10T12:00:00+01:00")) == nil)
  }

  // MARK: Rituals

  @Test func ritualDayLaddersCountLocalDaysWithARecordedOffset() {
    var events = [
      Self.ritual(.dailyPlanning, Self.nov(2, 8)), Self.ritual(.dailyPlanning, Self.nov(2, 12)),
      Self.ritual(.dailyPlanning, Self.nov(3, 8), offset: nil),
    ]
    for day in 4...12 { events.append(Self.ritual(.dailyPlanning, Self.nov(day, 8))) }
    events.append(Self.ritual(.shutdown, Self.nov(13, 18)))
    let result = evaluate(events)
    #expect(
      earned("first-light", result) == [1: Self.at(Self.nov(2, 8)), 2: Self.at(Self.nov(12, 8))])
    #expect(earned("lights-out", result) == [1: Self.at(Self.nov(13, 18))])
    #expect(result.progress["first-light"] == 10)
  }

  @Test func bookendsYoruKitsuAndClosingTheLoopNeedTheOrderOnOneLocalDay() {
    let goal = UUID()
    let events = [
      // Shutdown before planning, then planning before shutdown on two days.
      Self.ritual(.shutdown, Self.nov(2, 7)), Self.ritual(.dailyPlanning, Self.nov(2, 8)),
      Self.ritual(.dailyPlanning, Self.nov(3, 8)), Self.ritual(.shutdown, Self.nov(3, 18)),
      Self.ritual(.dailyPlanning, Self.nov(4, 8)), Self.ritual(.shutdown, Self.nov(5, 18)),
      Self.ritual(.dailyPlanning, Self.nov(6, 8)), Self.ritual(.shutdown, Self.nov(6, 18)),
      Self.ritual(.dailyPlanning, Self.nov(9, 8)), Self.ritual(.shutdown, Self.nov(9, 23)),
      // Weekly Review then Shutdown the same day; a review the day before doesn't count.
      Self.ritual(.weeklyReview, Self.nov(10, 17)), Self.ritual(.shutdown, Self.nov(11, 18)),
      Self.ritual(.weeklyReview, Self.nov(12, 17)), Self.ritual(.shutdown, Self.nov(12, 19)),
      Self.event(.swapped, Self.nov(13, 7)), Self.ritual(.dailyPlanning, Self.nov(13, 8)),
      Self.event(.swapped, Self.nov(14, 7)), Self.ritual(.dailyPlanning, Self.nov(15, 8)),
      Self.event(.swapped, Self.nov(15, 10)),
      Self.ritual(.weeklyReview, Self.nov(16, 9)),
      Self.event(.checkIn(hasNote: false), Self.nov(16, 10), goal: goal),
      Self.event(.checkIn(hasNote: false), Self.nov(17, 10), goal: goal),
      Self.ritual(.weeklyReview, Self.nov(17, 11)),
    ]
    let result = evaluate(events)
    #expect(earned("bookends", result) == [1: Self.at(Self.nov(9, 23))])
    #expect(earned("yorus-night-shift", result) == [1: Self.at(Self.nov(12, 19))])
    #expect(earned("kitsus-plan-b", result) == [1: Self.at(Self.nov(15, 10))])
    #expect(earned("closing-the-loop", result) == [1: Self.at(Self.nov(17, 11))])
  }

  @Test func ritualsAtTheSameInstantAreNotInOrder() {
    let goal = UUID()
    var bookends: [AchievementEvent] = []
    for day in 2...4 {
      bookends += [
        Self.ritual(.dailyPlanning, Self.nov(day, 8)), Self.ritual(.shutdown, Self.nov(day, 8)),
      ]
    }
    #expect(evaluate(bookends).progress["bookends"] == 0)
    let sameInstant = [
      Self.ritual(.weeklyReview, Self.nov(6, 18)), Self.ritual(.shutdown, Self.nov(6, 18)),
      Self.ritual(.dailyPlanning, Self.nov(9, 8)), Self.event(.swapped, Self.nov(9, 8)),
      Self.event(.checkIn(hasNote: false), Self.nov(10, 9), goal: goal),
      Self.ritual(.weeklyReview, Self.nov(10, 9)),
    ]
    let result = evaluate(sameInstant)
    #expect(earned("yorus-night-shift", result).isEmpty)
    #expect(earned("kitsus-plan-b", result).isEmpty)
    #expect(earned("closing-the-loop", result).isEmpty)
    // An Annual Review at the same instant as either check-in isn't between them.
    let first = Self.event(.checkIn(hasNote: false), Self.nov(11), goal: goal)
    let second = Self.event(.checkIn(hasNote: false), Self.nov(12), goal: goal)
    #expect(
      earnedOnce("passing-the-torch", [first, Self.ritual(.annualReview, Self.nov(11)), second])
        == nil)
    #expect(
      earnedOnce("passing-the-torch", [first, Self.ritual(.annualReview, Self.nov(12)), second])
        == nil)
  }

  @Test func leapCatNeedsTheTwentyNinthOfFebruary() {
    for time in ["2027-02-28T12:00:00+01:00", "2027-03-29T12:00:00+01:00"] {
      #expect(earnedOnce("leap-cat", [Self.ritual(.dailyPlanning, time)]) == nil, "\(time)")
    }
    #expect(
      earnedOnce("leap-cat", [Self.ritual(.dailyPlanning, "2028-02-29T12:00:00+01:00")]) != nil)
  }

  @Test func sundayBestAndYearInReviewUseTheStatsPeriods() {
    // Sunday 8 and Monday 9 November.
    let reviews = [
      Self.ritual(.weeklyReview, "2026-11-08T10:00:00+01:00"),
      Self.ritual(.weeklyReview, "2026-11-09T10:00:00+01:00"),
      Self.ritual(.weeklyReview, "2026-11-10T10:00:00+01:00"),
    ]
    #expect(evaluate(reviews).progress["sunday-best"] == 2)
    let sundayWeeks = StatsCalendar(firstWeekday: 1, yearStart: .newYear)
    #expect(evaluate(reviews, calendar: sundayWeeks).progress["sunday-best"] == 1)

    let annual = [
      Self.ritual(.annualReview, "2027-02-28T10:00:00+01:00"),
      Self.ritual(.annualReview, "2027-03-01T10:00:00+01:00"),
      Self.ritual(.annualReview, "2027-12-01T10:00:00+01:00"),
    ]
    #expect(evaluate(annual).progress["year-in-review"] == 1)
    let march = StatsCalendar(firstWeekday: 2, yearStart: MonthDay(month: 3, day: 1))
    #expect(evaluate(annual, calendar: march).progress["year-in-review"] == 2)
  }

  @Test func fullHouseCatCameBackAndCalendarSurprises() {
    let four: [AchievementEvent] = [
      Self.ritual(.dailyPlanning, Self.nov(2), offset: nil),
      Self.event(.ritualSkipped(.shutdown), Self.nov(2, 18)),
      Self.ritual(.weeklyReview, Self.nov(3)), Self.ritual(.annualReview, Self.nov(4)),
      Self.ritual(.dailyPlanning, Self.nov(5)), Self.ritual(.shutdown, Self.nov(6, 18)),
    ]
    let result = evaluate(four)
    // The last of the four first completions; a skip isn't a completion.
    #expect(earned("full-house", result) == [1: Self.at(Self.nov(6, 18))])
    #expect(earned("the-cat-came-back", result) == [1: Self.at(Self.nov(6, 18))])
    #expect(
      earnedOnce(
        "the-cat-came-back",
        [
          Self.ritual(.shutdown, Self.nov(1)), Self.event(.ritualSkipped(.shutdown), Self.nov(2)),
          Self.ritual(.dailyPlanning, Self.nov(3)),
        ]) == nil)

    #expect(earnedOnce("black-cat", [Self.ritual(.shutdown, "2026-11-13T18:00:00+01:00")]) != nil)
    #expect(earnedOnce("black-cat", [Self.ritual(.shutdown, "2026-12-13T18:00:00+01:00")]) == nil)
    #expect(earnedOnce("black-cat", [Self.ritual(.shutdown, "2026-11-12T23:30:00Z")]) != nil)
    #expect(
      earnedOnce("leap-cat", [Self.ritual(.weeklyReview, "2028-02-29T10:00:00+01:00")]) != nil)
    #expect(
      earnedOnce("leap-cat", [Self.ritual(.weeklyReview, "2028-03-01T00:30:00+01:00")]) == nil)
    #expect(
      earnedOnce("noels-out-of-office", [Self.ritual(.shutdown, "2026-12-18T00:10:00+01:00")])
        != nil)
    #expect(
      earnedOnce("noels-out-of-office", [Self.ritual(.shutdown, "2026-12-25T18:00:00+01:00")])
        == nil)
    #expect(
      earnedOnce("noels-out-of-office", [Self.ritual(.dailyPlanning, "2026-12-20T08:00:00+01:00")])
        == nil)
  }

  // MARK: Replay

  /// SplitMix64, so every run draws the same logs.
  struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
      state &+= 0x9E37_79B9_7F4A_7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
      z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
      return z ^ (z >> 31)
    }
  }

  static func randomLog(_ random: inout Seeded, count: Int) -> [AchievementEvent] {
    let tasks = (0..<12).map { _ in UUID() }
    let goals = (0..<3).map { _ in UUID() }
    let start = at("2026-01-01T00:00:00Z")
    var events: [AchievementEvent] = []
    for index in 0..<count {
      // Distinct instants over two years, so order never depends on ties.
      let time = start.addingTimeInterval(
        Double(index) * 7919 * 13 + Double.random(in: 0..<60, using: &random))
      let task = tasks.randomElement(using: &random)!
      let goal = goals.randomElement(using: &random)!
      let offset: Int? =
        Bool.random(using: &random) ? [3600, 7200, -18000].randomElement(using: &random) : nil
      let statuses: [TaskItem.Status] = [.next, .someday, .waiting]
      let kinds: [AchievementEvent.Kind] = [
        .done(
          occurrence: ["", "a", "b", nil].randomElement(using: &random)!,
          timeKnown: Int.random(in: 0..<5, using: &random) > 0),
        .reopened, .dropped, .merged(into: tasks.randomElement(using: &random)!),
        .statusChanged(
          from: statuses.randomElement(using: &random)!, to: statuses.randomElement(using: &random)!
        ),
        .swapped, .inboxCleared, .projectRecovered, .projectStatus(to: .done),
        .goalStatus(to: [.achieved, .dropped, .active].randomElement(using: &random)!),
        .goalCreated,
        .ritualDone(Ritual.Kind.allCases.randomElement(using: &random)!),
        .ritualSkipped(Ritual.Kind.allCases.randomElement(using: &random)!),
        .checkIn(hasNote: Bool.random(using: &random)),
      ]
      events.append(
        AchievementEvent(
          kinds.randomElement(using: &random)!, evidence: "e\(index)", at: time, utcOffset: offset,
          taskID: task, projectID: goal, goalID: goal))
    }
    return events
  }

  @Test(arguments: [1, 2, 3, 4, 5])
  func replayIsTheSameInAnyInputOrderAndPrefixByPrefix(_ seed: UInt64) {
    var random = Seeded(state: seed)
    let log = Self.randomLog(&random, count: 400)
    let full = evaluate(log)
    #expect(!full.crossings.isEmpty)
    #expect(evaluate(log.shuffled(using: &random)).crossings == full.crossings)
    // Evaluating after each event arrives, keeping each tier's first date, is the one-shot replay.
    var ledger: [String: AchievementCrossing] = [:]
    for end in stride(from: 1, through: log.count, by: 7) + [log.count] {
      for crossing in evaluate(Array(log.prefix(end))).crossings {
        let key = "\(crossing.badgeID)#\(crossing.tier)"
        if ledger[key] == nil { ledger[key] = crossing }
        #expect(ledger[key] == crossing)
      }
    }
    #expect(ledger.count == full.crossings.count)
  }
}
