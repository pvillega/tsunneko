import Foundation

// MARK: Capacity (C16, Q14)

public struct Capacity: Hashable, Sendable {
  public enum Level: String, Sendable { case ok, amber, red }

  public var availableMinutes: Int
  public var plannedMinutes: Int

  public var load: Double {
    availableMinutes > 0 ? Double(plannedMinutes) / Double(availableMinutes) : .infinity
  }

  /// Amber above 85%, red above 100% (Q14).
  public var level: Level {
    if plannedMinutes == 0 { return .ok }
    return load > 1 ? .red : load > 0.85 ? .amber : .ok
  }
}

extension EngineContext {
  /// Configured hours in `week` minus busy calendar time, against the likely estimates of `planned`.
  ///
  /// Work areas lose their share of a holiday (half for a half holiday), pro rata over work days.
  public func capacity(week: DateInterval, planned: [TaskItem]) -> Capacity {
    var workDays = 0
    var holidayDays = 0.0
    var day = calendar.startOfDay(for: week.start)
    while day < week.end {
      let weekday = calendar.component(.weekday, from: day)
      let scheduled = workHours.contains {
        if case .weekly(let days, _, _) = $0 { return days.contains(weekday) }
        return false
      }
      if scheduled {
        workDays += 1
        if let holiday = holiday(on: day) { holidayDays += holiday.isHalf ? 0.5 : 1 }
      }
      day = calendar.date(byAdding: .day, value: 1, to: day)!
    }
    var minutes = 0.0
    for area in areas {
      var hours = area.weeklyHours
      if area.kind == .work, workDays > 0 { hours *= 1 - holidayDays / Double(workDays) }
      minutes += hours * 60
    }
    // Marks affect outcomes, not scheduled load (as in `calendarLoad`); overlaps count once.
    // isCommitment already leaves out free, declined and all-day events.
    var unmarked = self
    unmarked.marks = [:]
    let busy =
      Self.union(
        events.filter { unmarked.isCommitment($0) }
          .compactMap {
            DateInterval(start: $0.start, end: max($0.start, $0.end)).intersection(with: week)
          }
      )
      .reduce(0.0) { $0 + $1.duration / 60 }
    let plannedMinutes = planned.filter { $0.status == .next }
      .reduce(0) { $0 + ($1.estimate?.likely ?? 0) }
    return Capacity(
      availableMinutes: max(0, Int(minutes - busy)), plannedMinutes: plannedMinutes)
  }
}

// MARK: Limits (C13, Q16)

public struct LimitSettings: Hashable, Sendable {
  /// Active This year and Next two years goals per area (Newport's missions; long term not counted).
  public var goalsPerArea = 2
  public var activeWorkProjects = 5
  public var activePersonalProjects = 4
  public var plannedCapacityFraction = 1.0
  public var tasksInDailyPlan = 5

  public init() {}
}

/// A limit that is exceeded. The app warns; it never blocks (C13).
public enum LimitWarning: Hashable, Sendable {
  case goals(areaID: UUID, count: Int, limit: Int)
  case activeProjects(kind: Area.Kind, count: Int, limit: Int)
  case plannedHours(load: Double, limit: Double)
  case dailyPlan(count: Int, limit: Int)
}

public func limitWarnings(
  areas: [Area], projects: [Project], goals: [Goal], capacity: Capacity?,
  dailyPlanCount: Int, limits: LimitSettings = LimitSettings()
) -> [LimitWarning] {
  var warnings: [LimitWarning] = []
  for area in areas {
    let count = goals.filter { $0.areaID == area.id && $0.status == .active && $0.isNearTerm }
      .count
    if count > limits.goalsPerArea {
      warnings.append(.goals(areaID: area.id, count: count, limit: limits.goalsPerArea))
    }
  }
  let kinds = Dictionary(uniqueKeysWithValues: areas.map { ($0.id, $0.kind) })
  let active = projects.filter { $0.status == .active }
  let work = active.filter { kinds[$0.areaID] == .work }.count
  // Free time is protected, not limited (Q17), so only personal areas count here.
  let personal = active.filter { kinds[$0.areaID] == .personal }.count
  if work > limits.activeWorkProjects {
    warnings.append(.activeProjects(kind: .work, count: work, limit: limits.activeWorkProjects))
  }
  if personal > limits.activePersonalProjects {
    warnings.append(
      .activeProjects(kind: .personal, count: personal, limit: limits.activePersonalProjects))
  }
  // Nothing planned is never over capacity, even in a week with no hours (as in `level`).
  if let capacity, capacity.plannedMinutes > 0, capacity.load > limits.plannedCapacityFraction {
    warnings.append(.plannedHours(load: capacity.load, limit: limits.plannedCapacityFraction))
  }
  if dailyPlanCount > limits.tasksInDailyPlan {
    warnings.append(.dailyPlan(count: dailyPlanCount, limit: limits.tasksInDailyPlan))
  }
  return warnings
}

// MARK: Snooze (C9)

public enum SnoozePreset: String, CaseIterable, Sendable {
  case oneHour, laterToday, tomorrow, nextWeek

  /// When the snooze ends. `morningMinute` is when a day starts for the owner, such as 9:00.
  /// Later today is three hours ahead; if that crosses midnight, it becomes tomorrow morning.
  public func until(from now: Date, calendar: Calendar, morningMinute: Int = 9 * 60) -> Date {
    let today = calendar.startOfDay(for: now)
    let tomorrowMorning = calendar.date(
      atMinute: morningMinute, of: calendar.date(byAdding: .day, value: 1, to: today)!)!
    switch self {
    case .oneHour:
      return now.addingTimeInterval(3600)
    case .laterToday:
      let later = now.addingTimeInterval(3 * 3600)
      return calendar.isDate(later, inSameDayAs: now) ? later : tomorrowMorning
    case .tomorrow:
      return tomorrowMorning
    case .nextWeek:
      let week = calendar.dateInterval(of: .weekOfYear, for: now)!
      return calendar.date(atMinute: morningMinute, of: week.end)!
    }
  }
}

// MARK: Final Version Perfected (C15, Q12)

/// Orders items with Mark Forster's Final Version Perfected.
///
/// The first item is marked. Scanning forward, the owner is asked whether they want to do each item
/// more than the last marked one; a yes marks it. At the end of the list the last marked item is
/// next in the order; scanning resumes after it against the previous mark.
public struct FVPSession<Item: Hashable & Sendable>: Sendable {
  public struct Question: Hashable, Sendable {
    public var candidate: Item
    public var benchmark: Item
  }

  public private(set) var ordered: [Item] = []
  private var remaining: [Item]
  private var marks: [Item] = []
  private var scan = 0

  public init(items: [Item]) {
    remaining = items
    advance()
  }

  /// The next comparison, or nil once every item is ordered.
  public private(set) var question: Question?

  /// Answers the current question: true when the owner wants the candidate more than the benchmark.
  public mutating func answer(preferCandidate: Bool) {
    guard let question else { return }
    if preferCandidate { marks.append(question.candidate) }
    scan += 1
    advance()
  }

  private mutating func advance() {
    while !remaining.isEmpty {
      if marks.isEmpty {
        marks = [remaining[0]]
        scan = 1
      }
      if scan < remaining.count {
        question = Question(candidate: remaining[scan], benchmark: marks.last!)
        return
      }
      let next = marks.removeLast()
      let index = remaining.firstIndex(of: next)!
      ordered.append(next)
      remaining.remove(at: index)
      scan = index
    }
    question = nil
  }
}
