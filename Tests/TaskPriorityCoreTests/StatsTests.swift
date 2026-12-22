import Foundation
import Testing

@testable import TaskPriorityCore

private func day(_ text: String) -> LocalDay { LocalDay(iso: text)! }

private func utc(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

@Suite struct StatsPeriodTests {
  @Test func weeksStartOnTheMacsFirstWeekday() {
    let saturday = day("2026-12-12")
    let monday = StatsCalendar(firstWeekday: 2, yearStart: .newYear)
    let sunday = StatsCalendar(firstWeekday: 1, yearStart: .newYear)
    #expect(
      monday.period(.week, containing: saturday).range == day("2026-12-07")...day("2026-12-13"))
    #expect(
      sunday.period(.week, containing: saturday).range == day("2026-12-06")...day("2026-12-12"))
    // Sunday is the last day of a Monday week and the first of a Sunday week.
    let sundayDay = day("2026-12-13")
    #expect(monday.period(.week, containing: sundayDay).start == day("2026-12-07"))
    #expect(sunday.period(.week, containing: sundayDay).start == day("2026-12-13"))
  }

  @Test func yearsRunFromOneAnnualReviewToTheNext() {
    let september = StatsCalendar(firstWeekday: 2, yearStart: MonthDay(month: 9, day: 1))
    #expect(
      september.period(.year, containing: day("2026-08-31")).range
        == day("2025-09-01")...day("2026-08-31"))
    #expect(
      september.period(.year, containing: day("2026-09-01")).range
        == day("2026-09-01")...day("2027-08-31"))
    // A review on 29 February starts on the 28th in a common year.
    let leap = StatsCalendar(firstWeekday: 2, yearStart: MonthDay(month: 2, day: 29))
    #expect(
      leap.period(.year, containing: day("2027-03-01")).range == day(
        "2027-02-28")...day("2028-02-28"))
    #expect(leap.period(.year, containing: day("2028-02-29")).start == day("2028-02-29"))
    // Months stay calendar months whatever the review date.
    #expect(
      september.period(.month, containing: day("2028-02-10")).range
        == day("2028-02-01")...day("2028-02-29"))
  }

  @Test func soFarComparesWithTheSamePointInThePreviousPeriod() {
    let calendar = StatsCalendar(firstWeekday: 2, yearStart: MonthDay(month: 9, day: 1))
    let year = calendar.period(.year, containing: day("2029-12-14"))
    let soFar = calendar.comparison(for: year, today: day("2029-12-14"))
    #expect(soFar.current == day("2029-09-01")...day("2029-12-14"))
    #expect(soFar.previous == day("2028-09-01")...day("2028-12-14"))
    // 31 March against February: the shorter month's last day.
    let march = calendar.period(.month, containing: day("2027-03-31"))
    #expect(
      calendar.comparison(for: march, today: day("2027-03-31")).previous.upperBound
        == day("2027-02-28"))
    // On February's last day, still under way, January is compared up to the 28th too.
    let february = calendar.period(.month, containing: day("2027-02-28"))
    #expect(
      calendar.comparison(for: february, today: day("2027-02-28")).previous
        == day("2027-01-01")...day("2027-01-28"))
    // A finished period compares with the whole previous one.
    let week = calendar.period(.week, containing: day("2026-12-09"))
    let finished = calendar.comparison(for: week, today: day("2026-12-20"))
    #expect(finished.current == week.range)
    #expect(finished.previous == day("2026-11-30")...day("2026-12-06"))
  }

  @Test func onlyAFullDateReadsAsADay() {
    #expect(LocalDay(iso: "2026-12-07") == LocalDay(year: 2026, month: 12, day: 7))
    #expect(LocalDay(iso: "2026-12") == nil)
    #expect(LocalDay(iso: "2026-12-07-01") == nil)
  }

  @Test func aDayIsStoredAsItsDate() throws {
    let data = try JSONEncoder().encode([day("2026-12-07")])
    #expect(String(decoding: data, as: UTF8.self) == #"["2026-12-07"]"#)
    #expect(try JSONDecoder().decode([LocalDay].self, from: data) == [day("2026-12-07")])
  }

  @Test func anEventStaysOnTheLocalDayItHappened() {
    // 23:30 in Madrid (UTC+1) is 22:30 UTC.
    let lateEvening = utc("2026-12-09T22:30:00Z")
    let newYork = TimeZone(identifier: "America/New_York")!
    #expect(LocalDay(lateEvening, utcOffset: 3600, timeZone: newYork) == day("2026-12-09"))
    // Recorded with its offset it stays put after a trip; without one it follows the Mac.
    #expect(LocalDay(lateEvening, utcOffset: 9 * 3600, timeZone: newYork) == day("2026-12-10"))
    #expect(LocalDay(lateEvening, utcOffset: nil, timeZone: newYork) == day("2026-12-09"))
    #expect(
      LocalDay(utc("2026-12-10T04:30:00Z"), utcOffset: nil, timeZone: newYork) == day("2026-12-09"))
  }
}

@Suite struct StatsEngineTests {
  let task = (a: UUID(), b: UUID(), c: UUID())

  func value(_ values: [StatValue], _ metric: String) -> Double? {
    values.first { $0.metric == metric && $0.group == .all }?.value
  }

  @Test func estimateSharesUseOnlyAnswersInEachLikelyBand() {
    let today = day("2026-12-07")
    func done(_ likely: Int?, _ answer: EstimateFeedback? = nil, width: Int? = nil) -> StatEvent {
      StatEvent(
        .done, day: today, at: today.utcMidnight, estimateLikely: likely,
        estimateWidth: width, feedback: answer)
    }
    func stats(_ events: [StatEvent]) -> [StatValue] {
      StatsEngine.compute(
        StatsInput(events: events, dataStart: [.log: today, .feedback: today]), range: today...today
      )
    }
    let values = stats([
      done(0, .shorter, width: 0), done(15, .longer, width: 15), done(16, .aboutRight),
      done(60, .aboutRight), done(61, .longer), done(10), done(nil), done(nil),
    ])
    #expect(value(values, "estimates.missing") == 2)
    #expect(value(values, "estimates.coverage") == 75)
    #expect(value(values, "estimates.width.mean") == 7.5)
    #expect(value(values, "estimates.upTo15.answered") == 2)
    #expect(value(values, "estimates.upTo15.shorter") == 50)
    #expect(value(values, "estimates.upTo15.aboutRight") == 0)
    #expect(value(values, "estimates.upTo15.longer") == 50)
    #expect(value(values, "estimates.from16To60.answered") == 2)
    #expect(value(values, "estimates.from16To60.aboutRight") == 100)
    #expect(value(values, "estimates.over60.longer") == 100)
    #expect(value(stats([done(15)]), "estimates.upTo15.shorter") == nil)
    #expect(value(stats([done(nil)]), "estimates.coverage") == 0)
    #expect(value(stats([done(nil)]), "estimates.width.mean") == nil)
    #expect(value(stats([]), "estimates.coverage") == nil)
  }

  @Test func picksAndPlansCountOnlyWhenDoneTheSameDay() {
    let monday = day("2026-12-07")
    let tuesday = day("2026-12-08")
    let input = StatsInput(
      events: [
        StatEvent(.pickShown, day: monday, at: utc("2026-12-07T09:00:00Z"), taskID: task.a),
        StatEvent(.pickShown, day: monday, at: utc("2026-12-07T10:00:00Z"), taskID: task.b),
        StatEvent(.done, day: monday, at: utc("2026-12-07T11:00:00Z"), taskID: task.a),
        // Done the next day: the pick was not finished on the day it was shown.
        StatEvent(.done, day: tuesday, at: utc("2026-12-08T11:00:00Z"), taskID: task.b),
        StatEvent(.planned, day: tuesday, at: utc("2026-12-08T08:00:00Z"), taskID: task.b),
        StatEvent(.planned, day: tuesday, at: utc("2026-12-08T08:00:00Z"), taskID: task.c),
      ], dataStart: [.log: monday, .newEvents: monday])
    let week = StatsEngine.compute(input, range: monday...day("2026-12-13"))
    #expect(value(week, "picks.shown") == 2)
    #expect(value(week, "picks.finished") == 1)
    #expect(value(week, "plan.planned") == 2)
    #expect(value(week, "plan.kept") == 1)
    #expect(value(week, "tasks.done") == 2)
  }

  @Test func neglectCountsOnlyWhatHappensInTheRange() {
    let project = UUID()
    func log(_ kind: StatEvent.Kind, _ at: String) -> StatEvent {
      let date = utc(at)
      return StatEvent(
        kind, day: LocalDay(date, utcOffset: 0, timeZone: .gmt), at: date, projectID: project)
    }
    var input = StatsInput(
      events: [
        // Two episodes on Monday, before the range.
        log(.projectStarving, "2026-12-07T10:00:00Z"),
        log(.projectRecovered, "2026-12-07T11:00:00Z"),
        log(.projectStarving, "2026-12-07T14:00:00Z"),
        log(.projectRecovered, "2026-12-07T15:00:00Z"),
        // Starving from Tuesday night until Thursday, after the range ends.
        log(.projectStarving, "2026-12-08T22:00:00Z"),
        log(.projectRecovered, "2026-12-10T02:00:00Z"),
      ], dataStart: [.newEvents: day("2026-12-01")])
    input.timeZone = .gmt
    let values = StatsEngine.compute(input, range: day("2026-12-08")...day("2026-12-09"))
    func projectValue(_ metric: String) -> Double? {
      values.first { $0.metric == metric && $0.group == .project && $0.groupID == project }?.value
    }
    #expect(projectValue("projects.starved") == 1)
    #expect(projectValue("projects.recovered") == 0)
    // Tuesday 22:00 to the end of Wednesday: still starving when the range ends.
    #expect(projectValue("projects.neglectedMinutes") == 1560)
    #expect(projectValue("projects.recoveryMinutes.mean") == nil)
  }

  @Test func unplannedCountsOnlyDaysWithAPlanAndZeroDaysOnlyTheInbox() {
    let monday = day("2026-12-07")
    let tuesday = day("2026-12-08")
    let wednesday = day("2026-12-09")
    let input = StatsInput(
      events: [
        StatEvent(.planned, day: monday, at: utc("2026-12-07T08:00:00Z"), taskID: task.a),
        StatEvent(.done, day: monday, at: utc("2026-12-07T10:00:00Z"), taskID: task.b),
        // No plan on Tuesday, so nothing done then is outside a plan.
        StatEvent(.done, day: tuesday, at: utc("2026-12-08T10:00:00Z"), taskID: task.c),
      ],
      samples: [
        StatSample(day: monday, metric: StatMetric.inboxSample, value: 3),
        StatSample(day: monday, metric: "calendar.timeOffToday", value: 0),
        StatSample(day: tuesday, metric: "calendar.unmarked", value: 0),
        StatSample(day: wednesday, metric: StatMetric.inboxSample, value: 0),
      ], dataStart: [.log: monday, .newEvents: monday, .samples: monday])
    let values = StatsEngine.compute(input, range: monday...wednesday)
    #expect(value(values, "plan.unplanned") == 1)
    #expect(value(values, "inbox.zeroDays") == 1)
  }

  @Test func weeklyAdherenceUsesOnlyThePlansOfWeeksInTheRange() {
    let monday = day("2026-12-07")
    // A year of earlier weekly plans, none of them about this week.
    var plans = Dictionary(
      uniqueKeysWithValues: (1...52).map { (monday.adding(days: -7 * $0), Set([task.b])) })
    plans[monday] = [task.a]
    let input = StatsInput(
      events: [
        StatEvent(.done, day: day("2026-12-08"), at: utc("2026-12-08T10:00:00Z"), taskID: task.a)
      ],
      weeklyPlans: plans, dataStart: [.log: day("2025-01-01")])
    let week = StatsEngine.compute(input, range: monday...day("2026-12-13"))
    #expect(value(week, "weeklyPlan.planned") == 1)
    #expect(value(week, "weeklyPlan.kept") == 1)
  }

  @Test func countsIncludeEventsWhateverTheirTag() {
    let monday = day("2026-12-07")
    let at = utc("2026-12-07T09:00:00Z")
    let input = StatsInput(
      events: [
        StatEvent(.swapped, day: monday, at: at, projectID: UUID(), tag: "starving"),
        StatEvent(.snoozed, day: monday, at: at, tag: "cueDue"),
        StatEvent(.snoozed, day: monday, at: at),
        // Only a check-in counts as one, whatever another event's tag says.
        StatEvent(.checkIn, day: monday, at: at, goalID: UUID(), tag: "stuck"),
        StatEvent(.goalDropped, day: monday, at: at, goalID: UUID(), tag: "stuck"),
      ], dataStart: [.log: monday, .newEvents: monday])
    let values = StatsEngine.compute(input, range: monday...monday)
    #expect(value(values, "projects.swapped") == 1)
    #expect(value(values, "tasks.snoozed") == 2)
    #expect(value(values, "goals.checkIns.stuck") == 1)
  }

  @Test func newEventMetricsHaveNoDataBeforeTheyShipped() {
    let shipped = day("2026-12-12")
    let input = StatsInput(
      events: [StatEvent(.done, day: day("2026-12-08"), at: utc("2026-12-08T10:00:00Z"))],
      dataStart: [.log: day("2026-12-07"), .newEvents: shipped])
    let before = StatsEngine.compute(input, range: day("2026-12-07")...day("2026-12-11"))
    #expect(value(before, "tasks.done") == 1)
    // Not recorded yet is no data, not 0.
    #expect(value(before, "picks.shown") == nil)
    #expect(value(before, "inbox.size.end") == nil)
    let week = StatsEngine.compute(input, range: day("2026-12-07")...day("2026-12-13"))
    let picks = week.first { $0.metric == "picks.shown" }!
    #expect(picks.value == 0 && picks.partial)
    #expect(week.first { $0.metric == "tasks.done" }!.partial == false)
  }

  @Test func mediansAndSamplesFollowTheirOwnRules() {
    let monday = day("2026-12-07")
    let done = { (created: String, at: String) in
      StatEvent(.done, day: monday, at: utc(at), taskCreatedAt: utc(created))
    }
    let input = StatsInput(
      events: [
        done("2026-12-06T10:00:00Z", "2026-12-07T10:00:00Z"),  // 1 day
        done("2026-12-04T10:00:00Z", "2026-12-07T10:00:00Z"),  // 3 days
        done("2026-11-27T10:00:00Z", "2026-12-07T10:00:00Z"),  // 10 days
        done("2026-12-07T04:00:00Z", "2026-12-07T10:00:00Z"),  // 0.25 days
      ],
      samples: [
        StatSample(day: monday, metric: StatMetric.inboxSample, value: 0),
        StatSample(day: day("2026-12-09"), metric: StatMetric.inboxSample, value: 4),
        StatSample(day: day("2026-12-10"), metric: StatMetric.inboxSample, value: 2),
      ], dataStart: [.log: monday, .samples: monday])
    let week = StatsEngine.compute(input, range: monday...day("2026-12-13"))
    // Middle two of 0.25, 1, 3, 10.
    #expect(value(week, "time.toDone.median") == 2)
    // The last sample in the period, not the largest or a sum; days without one don't count.
    #expect(value(week, "inbox.size.end") == 2)
    #expect(value(week, "inbox.zeroDays") == 1)
  }
}
