import Foundation

/// A committed outcome above projects (GTD horizons 3 and 4). Goals act through the reviews, not
/// the Now engine: projects serve them, and the Weekly and Annual Reviews check them.
public struct Goal: Identifiable, Hashable, Sendable {
  /// This year runs to the next Annual Review; next two years and long term follow it.
  public enum Horizon: String, Sendable, Codable, CaseIterable {
    case thisYear, nextTwoYears, longTerm
  }

  /// No someday state: an aspiration not committed to is a Someday project or item.
  public enum Status: String, Sendable, Codable { case active, achieved, dropped }

  public var id: UUID
  public var name: String
  /// What is true when the goal is achieved.
  public var doneWhen: String
  /// Why it matters to the owner (self-concordance).
  public var why: String
  /// What could get in the way; optional (mental contrasting).
  public var obstacle: String
  public var areaID: UUID
  public var horizon: Horizon
  /// The calendar year it should be achieved by, if any.
  public var targetYear: Int?
  public var status: Status
  /// When it was marked achieved or dropped.
  public var closedAt: Date?

  public init(
    id: UUID = UUID(), name: String, doneWhen: String = "", why: String = "",
    obstacle: String = "", areaID: UUID, horizon: Horizon, targetYear: Int? = nil,
    status: Status = .active, closedAt: Date? = nil
  ) {
    self.id = id
    self.name = name
    self.doneWhen = doneWhen
    self.why = why
    self.obstacle = obstacle
    self.areaID = areaID
    self.horizon = horizon
    self.targetYear = targetYear
    self.status = status
    self.closedAt = closedAt
  }

  /// Short and mid-term goals are checked weekly and count toward the goals limit.
  public var isNearTerm: Bool { horizon != .longTerm }
}

/// A weekly check-in on a goal: the recorded progress the review asks for.
public struct GoalCheckIn: Identifiable, Hashable, Sendable {
  public enum Rating: String, Sendable, Codable, CaseIterable { case onTrack, slow, stuck }

  public var id: UUID
  public var goalID: UUID
  public var rating: Rating
  public var note: String
  public var at: Date

  public init(id: UUID = UUID(), goalID: UUID, rating: Rating, note: String = "", at: Date) {
    self.id = id
    self.goalID = goalID
    self.rating = rating
    self.note = note
    self.at = at
  }
}

/// The Annual Review date, a month and day. It also decides where "This year" ends.
public struct MonthDay: Hashable, Sendable, Codable {
  public var month: Int
  public var day: Int

  public init(month: Int, day: Int) {
    self.month = month
    self.day = day
  }

  public static let newYear = MonthDay(month: 1, day: 1)

  /// This month and day in `year`, at the start of the day. A day the month lacks, such as
  /// 29 February in a common year, becomes the month's last day.
  public func date(in year: Int, calendar: Calendar) -> Date {
    let first = calendar.date(from: DateComponents(year: year, month: month, day: 1))!
    let days = calendar.range(of: .day, in: .month, for: first)?.count ?? 28
    return calendar.date(byAdding: .day, value: min(max(day, 1), days) - 1, to: first)!
  }

  /// The most recent occurrence at or before `date`.
  public func last(onOrBefore date: Date, calendar: Calendar) -> Date {
    let year = calendar.component(.year, from: date)
    let thisYear = self.date(in: year, calendar: calendar)
    return thisYear <= date ? thisYear : self.date(in: year - 1, calendar: calendar)
  }

  /// The goal year containing `date`: from the last review date to the next one (exclusive).
  public func goalYear(containing date: Date, calendar: Calendar) -> DateInterval {
    let start = last(onOrBefore: date, calendar: calendar)
    let year = calendar.component(.year, from: start)
    return DateInterval(start: start, end: self.date(in: year + 1, calendar: calendar))
  }
}

extension Goal.Horizon {
  /// The horizon a goal due by the end of `targetYear` falls in at `now`. "This year" ends at the
  /// next Annual Review; "next two years" covers the two goal years after it. A past target year
  /// is still this year: it is overdue, not long term.
  public static func suggested(
    targetYear: Int, now: Date, review: MonthDay, calendar: Calendar
  ) -> Goal.Horizon {
    let due = calendar.date(from: DateComponents(year: targetYear + 1, month: 1, day: 1))!
    let goalYear = review.goalYear(containing: now, calendar: calendar)
    if due <= goalYear.end { return .thisYear }
    let endYear = calendar.component(.year, from: goalYear.end)
    if due <= review.date(in: endYear + 2, calendar: calendar) { return .nextTwoYears }
    return .longTerm
  }
}

/// A suggestion the Annual Review makes for one active goal.
public struct GoalReclassification: Hashable, Sendable {
  public var goal: Goal
  /// The horizon its target year now fits; nil for a This year goal without a target year, which
  /// the review asks about instead.
  public var suggested: Goal.Horizon?
}

/// Active goals whose target year now fits another horizon, then This year goals without a target
/// year, for the Annual Review's Reclassify step.
public func goalReclassifications(
  _ goals: [Goal], now: Date, review: MonthDay, calendar: Calendar
) -> [GoalReclassification] {
  var moves: [GoalReclassification] = []
  var questions: [GoalReclassification] = []
  for goal in goals where goal.status == .active {
    if let year = goal.targetYear {
      let horizon = Goal.Horizon.suggested(
        targetYear: year, now: now, review: review, calendar: calendar)
      if horizon != goal.horizon {
        moves.append(GoalReclassification(goal: goal, suggested: horizon))
      }
    } else if goal.horizon == .thisYear {
      questions.append(GoalReclassification(goal: goal, suggested: nil))
    }
  }
  return moves + questions
}
