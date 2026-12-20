public enum StreakKind: String, CaseIterable, Sendable {
  case dailyPlanning, shutdown, taskDone, weeklyReview
}

public struct Streak: Sendable {
  public enum Mark: Sendable {
    case kept, paused, safetyNet, healed, missed, pending
  }

  public let kind: StreakKind
  /// Only kept periods add to a run. Protected and healed gaps connect runs without adding credit.
  public let current: Int
  public let best: Int
  /// Oldest first, one mark per day or, for Weekly Review, per stats week.
  public let marks: [(period: StatPeriod, mark: Mark)]
  /// The run and best run as they stood after each mark, aligned with `marks`. A later heal
  /// doesn't rewrite them.
  public let runs: [(current: Int, best: Int)]

  /// The CSV and MCP ids of the run and best run, unit days (weeks for the Weekly Review).
  public var ids: (current: String, best: String) {
    ("streak.\(kind.rawValue).current", "streak.\(kind.rawValue).best")
  }

  public var unit: String { kind == .weeklyReview ? "weeks" : "days" }

  /// The run and best run at the end of `day`, or nil before data starts. A Weekly Review week
  /// counts once it has ended, so a month or year that ends mid-week leaves out reviews done
  /// after it; only the current week counts while it is under way.
  public func standing(through day: LocalDay) -> (current: Int, best: Int)? {
    marks.indices.last {
      marks[$0].period.end <= day || ($0 == marks.count - 1 && marks[$0].period.start <= day)
    }.map { runs[$0] }
  }
}

public enum StreakEngine {
  /// Every day from dataStart through today counts unless paused. A Weekly Review can be
  /// completed on any day of its week, even a day off. A whole week off needs no review.
  public static func compute(
    _ kind: StreakKind, kept: Set<LocalDay>, paused: Set<LocalDay>, calendar: StatsCalendar,
    dataStart: LocalDay?, today: LocalDay
  ) -> Streak {
    guard let dataStart, dataStart <= today else {
      return Streak(kind: kind, current: 0, best: 0, marks: [], runs: [])
    }
    let weekly = kind == .weeklyReview
    var marks: [(period: StatPeriod, mark: Streak.Mark)] = []
    var runs: [(current: Int, best: Int)] = []
    var current = 0
    var best = 0
    var netUsed: StatPeriod?
    var gap: (start: Int, priorRun: Int)?

    for period in calendar.periods(weekly ? .week : .day, overlapping: dataStart...today) {
      let first = max(period.start, dataStart)
      let days = (first.ordinal...min(period.end, today).ordinal).lazy.map(LocalDay.init(ordinal:))
      let mark: Streak.Mark
      if days.contains(where: { kept.contains($0) && (weekly || !paused.contains($0)) }) {
        mark = .kept
        current += 1
        if let pending = gap, current == (weekly ? 2 : 3) {
          for index in pending.start..<marks.count where marks[index].mark == .missed {
            marks[index].mark = .healed
          }
          current += pending.priorRun
          gap = nil
        }
        best = max(best, current)
      } else if period.end <= today && days.allSatisfy(paused.contains) {
        mark = .paused
      } else if period.end >= today {
        mark = .pending
      } else {
        // A review becomes a miss at the close of its week, so charge that month's net.
        let refill = calendar.period(weekly ? .month : .week, containing: period.end)
        // A miss after starting recovery ends that chance, even if the new net covers it.
        if current > 0 { gap = nil }
        if netUsed != refill {
          netUsed = refill
          mark = .safetyNet
        } else {
          if gap == nil { gap = (marks.count, current) }
          current = 0
          mark = .missed
        }
      }
      marks.append((period, mark))
      runs.append((current, best))
    }
    return Streak(kind: kind, current: current, best: best, marks: marks, runs: runs)
  }
}
