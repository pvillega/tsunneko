import TaskPriorityCore
import Testing

@Suite struct StreakTests {
  let monday = LocalDay(year: 2026, month: 12, day: 7)

  func run(
    _ kind: StreakKind = .dailyPlanning, kept: [Int], paused: [Int] = [], today: Int,
    firstWeekday: Int = 2
  ) -> Streak {
    StreakEngine.compute(
      kind, kept: Set(kept.map(monday.adding(days:))),
      paused: Set(paused.map(monday.adding(days:))),
      calendar: StatsCalendar(firstWeekday: firstWeekday, yearStart: .newYear),
      dataStart: monday, today: monday.adding(days: today))
  }

  @Test func secondMissRestartsTheRunUntilThreeKeptDaysJoinIt() {
    let before = run(kept: [0, 1, 2, 5, 6], today: 7)
    #expect(before.current == 2)
    #expect(before.best == 3)
    #expect(
      before.marks.map(\.mark) == [
        .kept, .kept, .kept, .safetyNet, .missed, .kept, .kept, .pending,
      ])
    let after = run(kept: [0, 1, 2, 5, 6, 7], today: 7)
    #expect(after.current == 6)
    #expect(after.best == 6)
    #expect(after.marks[4].mark == .healed)
  }

  @Test func interruptedRecoveryCanOnlyHealTheLaterGap() {
    let streak = run(kept: [0, 3, 6, 7, 8], today: 8)
    #expect(
      streak.marks.map(\.mark) == [
        .kept, .safetyNet, .missed, .kept, .healed, .healed, .kept, .kept, .kept,
      ])
    #expect(streak.current == 4)
    let protected = run(kept: [0, 1, 2, 5, 6, 8, 9, 10], today: 10)
    #expect(protected.marks[4].mark == .missed)
    #expect(protected.marks[7].mark == .safetyNet)
    #expect(protected.current == 5)
  }

  @Test func saturdayAndSundayUseDifferentNetsOnlyWithSundayStart() {
    let sunday = run(kept: [0, 1, 2, 3, 4], today: 7, firstWeekday: 1)
    let monday = run(kept: [0, 1, 2, 3, 4], today: 7)
    #expect(sunday.marks.suffix(3).map(\.mark) == [.safetyNet, .safetyNet, .pending])
    #expect(sunday.current == 5)
    #expect(monday.current == 0)
  }

  @Test func standingKeepsTheRunOfEachDayWhenALaterHealJoinsTheRuns() {
    let streak = run(kept: [0, 1, 2, 5, 6, 7], today: 7)
    #expect(streak.marks[4].mark == .healed)
    #expect(streak.runs.map(\.current) == [1, 2, 3, 3, 0, 1, 2, 6])
    #expect(streak.standing(through: monday.adding(days: -1)) == nil)
    #expect(streak.standing(through: monday.adding(days: 4))! == (0, 3))
    #expect(streak.standing(through: monday.adding(days: 9))! == (6, 6))
    // The week under way counts from today, not from its first day.
    let review = run(.weeklyReview, kept: [0, 10], today: 10)
    #expect(review.standing(through: monday.adding(days: 7))! == (1, 1))
    #expect(review.standing(through: monday.adding(days: 10))! == (2, 2))
    #expect(review.ids == ("streak.weeklyReview.current", "streak.weeklyReview.best"))
    #expect(review.unit == "weeks" && streak.unit == "days")
    // The week of 28 Dec ends in January, so its review on 1 Jan is not in December's standing.
    let december = run(.weeklyReview, kept: [0, 7, 14, 25], today: 30)
    #expect(december.standing(through: monday.adding(days: 24))! == (3, 3))
    #expect(december.standing(through: monday.adding(days: 27))! == (4, 4))
    // With Sunday weeks, the first week starts the day before data does.
    let sunday = run(.weeklyReview, kept: [0], today: 14, firstWeekday: 1)
    #expect(sunday.standing(through: monday.adding(days: -1)) == nil)
    // While the week of 28 Dec is under way, 31 Dec still leaves out its 1 Jan review.
    let newYear = run(.weeklyReview, kept: [0, 7, 14, 25], today: 25)
    #expect(newYear.standing(through: monday.adding(days: 24))! == (3, 3))
    #expect(newYear.standing(through: monday.adding(days: 25))! == (4, 4))
  }

  @Test func marksThroughAPastDayStopWhereItsStandingDoes() {
    let streak = run(kept: [0, 1, 2, 5, 6, 7], today: 7)
    #expect(streak.marks(through: monday.adding(days: -1)).isEmpty)
    let thursday = streak.marks(through: monday.adding(days: 3))
    #expect(thursday.map(\.mark) == [.kept, .kept, .kept, .safetyNet])
    #expect(streak.marks(through: monday.adding(days: 30)).count == 8)
    // A review week counts once it has ended, or from today while it is under way.
    let review = run(.weeklyReview, kept: [0, 10], today: 10)
    #expect(review.marks(through: monday.adding(days: 9)).map(\.mark) == [.kept])
    #expect(review.marks(through: monday.adding(days: 10)).map(\.mark) == [.kept, .kept])
  }

  @Test func daysOffNeitherCountNorBankUnusedNets() {
    let streak = run(.shutdown, kept: [0, 5], paused: Array(1...8), today: 11)
    #expect(streak.marks[1...8].allSatisfy { $0.mark == .paused })
    #expect(streak.marks.suffix(3).map(\.mark) == [.safetyNet, .missed, .pending])
    #expect(streak.best == 1)
    let healed = run(kept: [0, 3, 9, 10], paused: Array(4...8), today: 10)
    #expect(healed.marks[2].mark == .healed)
    #expect(healed.current == 4)
  }

  @Test func reviewNetUsesMonthOfWeekEndAndHealingTakesTwoReviews() {
    // Weeks ending Dec 27 and Jan 3 use separate nets. Jan 10 is uncovered.
    let before = run(.weeklyReview, kept: [0, 7, 35], today: 48)
    #expect(
      before.marks.map(\.mark) == [.kept, .kept, .safetyNet, .safetyNet, .missed, .kept, .pending])
    #expect(before.current == 1)
    let after = run(.weeklyReview, kept: [0, 7, 35, 48], today: 48)
    #expect(after.marks[4].mark == .healed)
    #expect(after.current == 4)
    #expect(after.best == 4)
  }

  @Test func reviewIgnoresOutOfRangeDaysAndPausesForAWholeWeekOff() {
    let streak = run(.weeklyReview, kept: [-1, 0, 16], paused: Array(7...13), today: 14)
    #expect(streak.marks.map(\.mark) == [.kept, .paused, .pending])
    #expect(streak.current == 1)
    // A week off that is still under way may yet get its review.
    let underWay = run(.weeklyReview, kept: [0], paused: Array(7...9), today: 9)
    #expect(underWay.marks.map(\.mark) == [.kept, .pending])
  }

  @Test func theFirstDayCountsOnItsOwnDay() {
    let first = run(kept: [0], today: 0)
    #expect(first.current == 1 && first.dataStart == monday)
  }
}
