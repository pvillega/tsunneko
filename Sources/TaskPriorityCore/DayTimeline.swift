import Foundation

/// Today against the clock: the commitments on the day strip, the next one that will take over
/// the Now view, and how much free time is left. Drives the strip, the fit bar and the countdown.
public struct DayTimeline: Hashable, Sendable {
  public struct Block: Hashable, Sendable {
    public var commitment: Commitment
    public var start: Date
    public var end: Date
    /// When it takes over the Now view: start minus travel and the buffer (Q7).
    public var takeover: Date
    /// When to leave: start minus travel, or the start when there is no travel.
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

  /// The first commitment that has not taken over yet.
  public var next: Block? { blocks.first { $0.takeover > now } }

  /// Free minutes before `next` takes over, or nil when nothing is left today.
  public var minutesUntilTakeover: Int? {
    next.map { Int($0.takeover.timeIntervalSince(now) / 60) }
  }

  /// The first commitment whose leave-by time is still to come.
  public var nextToLeave: Block? { blocks.first { $0.leaveBy > now } }

  /// The countdown, and the Now card's "min free" and fit bar: whole minutes until
  /// `nextToLeave`'s leave-by time, rounded up so it never shows less time than there is; nil when
  /// nothing is left today. The takeover starts `commitmentLeadMinutes` earlier, as a buffer.
  public var minutesUntilLeave: Int? { nextToLeave.map { minutes(until: $0.leaveBy) } }

  /// Whole minutes from now until `date`, rounded up, at least 0.
  public func minutes(until date: Date) -> Int {
    max(0, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
  }
}

extension EngineContext {
  public func dayTimeline() -> DayTimeline {
    let lead = Double(settings.commitmentLeadMinutes) * 60
    var blocks = events.filter {
      isCommitment($0) && $0.start < endOfToday && $0.end > startOfToday
    }.map {
      DayTimeline.Block(
        commitment: .event($0), start: $0.start, end: $0.end, takeover: takeoverStart($0),
        leaveBy: $0.start - Double($0.travelMinutes ?? 0) * 60)
    }
    for task in tasks where task.status == .next && task.isAppointment {
      guard let time = task.time, let end = appointmentEnd(task),
        calendar.isDate(time, inSameDayAs: now)
      else { continue }
      blocks.append(
        .init(
          commitment: .appointment(task), start: time, end: end, takeover: time - lead,
          leaveBy: time))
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
    var lower = startOfToday.addingTimeInterval(Double(hours.start) * 60)
    var upper = startOfToday.addingTimeInterval(Double(hours.end) * 60)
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
      freeMinutesLeft: Int(rest.duration / 60) - minutes(within: rest))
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
