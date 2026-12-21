import Foundation
import Testing

@testable import TaskPriorityCore

@Suite struct GoalTests {
  let calendar = Week.calendar
  let area = UUID()

  func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
  }

  @Test func horizonFromTargetYearWithTheDefaultReview() {
    let now = date(2026, 12, 8)
    let horizons = [2025, 2026, 2027, 2028, 2029].map {
      Goal.Horizon.suggested(targetYear: $0, now: now, review: .newYear, calendar: calendar)
    }
    // A past year is overdue, not long term.
    #expect(horizons == [.thisYear, .thisYear, .nextTwoYears, .nextTwoYears, .longTerm])
  }

  @Test func thisYearEndsAtTheNextAnnualReview() {
    // Review on 1 September: in December 2026 "this year" runs to 31 August 2027, so a goal due by
    // the end of 2027 is past it, and 2029 ends after the two goal years that follow.
    let september = MonthDay(month: 9, day: 1)
    let now = date(2026, 12, 8)
    let horizons = [2026, 2027, 2028, 2029].map {
      Goal.Horizon.suggested(targetYear: $0, now: now, review: september, calendar: calendar)
    }
    #expect(horizons == [.thisYear, .nextTwoYears, .nextTwoYears, .longTerm])
    // Before this year's review date, the goal year started last September.
    let interval = september.goalYear(containing: date(2026, 8, 31), calendar: calendar)
    #expect(interval.start == date(2025, 9, 1, 0) && interval.end == date(2026, 9, 1, 0))
    // At midnight on the review date the new goal year has begun.
    let review = september.goalYear(containing: date(2026, 9, 1, 0), calendar: calendar)
    #expect(review.start == date(2026, 9, 1, 0))
  }

  @Test func reclassifySuggestsMovesThenAsksAboutUndatedThisYearGoals() {
    let now = date(2027, 1, 1, 10)
    let moved = Goal(name: "Marathon", areaID: area, horizon: .nextTwoYears, targetYear: 2027)
    let kept = Goal(name: "House", areaID: area, horizon: .longTerm, targetYear: 2035)
    let undated = Goal(name: "Read more", areaID: area, horizon: .thisYear)
    let closed = Goal(
      name: "Old", areaID: area, horizon: .longTerm, targetYear: 2026, status: .achieved)
    let result = goalReclassifications(
      [undated, moved, kept, closed], now: now, review: .newYear, calendar: calendar)
    #expect(
      result == [
        GoalReclassification(goal: moved, suggested: .thisYear),
        GoalReclassification(goal: undated, suggested: nil),
      ])
  }

  @Test func annualReviewTriggersOnItsDateAndLastsTwoWeeks() {
    let ritual = Ritual.annualReview(date: MonthDay(month: 2, day: 29))
    // 29 February falls back to the 28th in a common year.
    #expect(
      ritual.lastTrigger(before: date(2027, 3, 1), calendar: calendar) == date(2027, 2, 28, 9))
    #expect(
      ritual.lastTrigger(before: date(2027, 2, 1), calendar: calendar) == date(2026, 2, 28, 9))
    let newYear = Ritual.annualReview()
    #expect(
      newYear.lastTrigger(before: date(2027, 1, 1, 9), calendar: calendar) == date(2027, 1, 1, 9))
    #expect(newYear.dueTrigger(now: date(2027, 1, 14), lastActed: nil, calendar: calendar) != nil)
    #expect(newYear.dueTrigger(now: date(2027, 1, 16), lastActed: nil, calendar: calendar) == nil)
    #expect(
      newYear.dueTrigger(now: date(2027, 1, 3), lastActed: date(2027, 1, 2), calendar: calendar)
        == nil)
  }
}
