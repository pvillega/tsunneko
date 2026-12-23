import Foundation

/// Today against the clock: the commitments on the day strip, the next one to leave for, and how
/// much free time is left. Drives the strip, the fit bar, the countdowns and the heads-up card.
public struct DayTimeline: Hashable, Sendable {
  public struct Block: Hashable, Sendable {
    public var commitment: Commitment
    public var start: Date
    public var end: Date
    /// When to leave, and when it takes over the Now view: start minus travel, or the start when
    /// there is no travel (Q7).
    public var leaveBy: Date
  }

  public var now: Date
  /// What the strip shows: today's work hours (8:00 to 20:00 on other days), widened to
  /// whole hours around the commitments.
  public var range: DateInterval
  /// Today's timed commitments, in start order.
  public var blocks: [Block]
  /// Minutes of commitments today, overlaps counted once.
  public var busyMinutes: Int
  /// Minutes from now to the end of `range` that no commitment covers.
  public var freeMinutesLeft: Int
  /// `EngineSettings.headsUpMinutes`.
  public var headsUpMinutes: Int

  /// The commitment with the earliest leave-by time still to come: it has not taken over yet.
  /// Travel can make a later commitment's leave-by come first; equal leave-by times go by start.
  public var next: Block? {
    blocks.filter { $0.leaveBy > now }.min {
      ($0.leaveBy, $0.start) < ($1.leaveBy, $1.start)
    }
  }

  /// The countdowns, and the Now card's "min free" and fit bar: whole minutes until `next`'s
  /// leave-by time, rounded up so it never shows less time than there is; nil when nothing is left
  /// today.
  public var minutesUntilLeave: Int? { next.map { minutes(until: $0.leaveBy) } }

  /// Whether `next` is within `headsUpMinutes` of its leave-by time, so the Now view shows it as a
  /// countdown card under the task.
  public var isHeadsUp: Bool {
    next.map { $0.leaveBy.timeIntervalSince(now) <= Double(headsUpMinutes) * 60 } ?? false
  }

  /// Whole minutes from now until `date`, rounded up, at least 0.
  public func minutes(until date: Date) -> Int {
    max(0, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
  }
}

extension EngineContext {
  public func dayTimeline() -> DayTimeline {
    var blocks = events.filter {
      isCommitment($0) && $0.start < endOfToday && $0.end > startOfToday
    }.map {
      DayTimeline.Block(
        commitment: .event($0), start: $0.start, end: $0.end, leaveBy: leaveBy($0))
    }
    for task in tasks where task.status == .next && task.isAppointment {
      guard let time = task.time, let end = appointmentEnd(task),
        calendar.isDate(time, inSameDayAs: now)
      else { continue }
      blocks.append(.init(commitment: .appointment(task), start: time, end: end, leaveBy: time))
    }
    blocks.sort { $0.start < $1.start }

    let weekday = calendar.component(.weekday, from: now)
    var hours = (start: 8 * 60, end: 20 * 60)
    if !isFullHoliday(now) {
      for case .weekly(let days, let start, let end) in workHours where days.contains(weekday) {
        hours = (start, end)
        break
      }
    }
    var lower = calendar.date(atMinute: hours.start, of: startOfToday)!
    var upper = calendar.date(atMinute: hours.end, of: startOfToday)!
    for block in blocks {
      lower = min(lower, block.start)
      upper = max(upper, block.end)
    }
    lower = max(
      calendar.dateInterval(of: .hour, for: max(lower, startOfToday))!.start, startOfToday)
    let lastHour = calendar.dateInterval(of: .hour, for: min(upper, endOfToday))!
    upper = lastHour.start == min(upper, endOfToday) ? lastHour.start : lastHour.end
    let range = DateInterval(start: lower, end: max(upper, lower))

    let busy = Self.union(blocks.map { DateInterval(start: $0.start, end: max($0.end, $0.start)) })
    func minutes(within window: DateInterval) -> Int {
      Int(busy.compactMap { $0.intersection(with: window)?.duration }.reduce(0, +) / 60)
    }
    let today = DateInterval(start: startOfToday, end: endOfToday)
    let rest = DateInterval(start: min(max(now, range.start), range.end), end: range.end)
    return DayTimeline(
      now: now, range: range, blocks: blocks, busyMinutes: minutes(within: today),
      freeMinutesLeft: Int(rest.duration / 60) - minutes(within: rest),
      headsUpMinutes: settings.headsUpMinutes)
  }

  /// Minutes the project is behind its expected share of the week so far; 0 when on share,
  /// nil when it has no share to keep (Q10).
  func minutesBehindShare(_ project: Project) -> Int? {
    guard project.status == .active, let area = area(project.areaID) else { return nil }
    let expected = project.share * area.weeklyHours * 60 * weekFractionElapsed
    guard expected > 0 else { return nil }
    let worked = Double(minutesWorkedThisWeek[project.id] ?? 0)
    return max(0, Int((expected - worked).rounded()))
  }

  static func union(_ intervals: [DateInterval]) -> [DateInterval] {
    var merged: [DateInterval] = []
    for interval in intervals.sorted(by: { $0.start < $1.start }) {
      if let last = merged.last, interval.start <= last.end {
        merged[merged.count - 1].end = max(last.end, interval.end)
      } else {
        merged.append(interval)
      }
    }
    return merged
  }
}
