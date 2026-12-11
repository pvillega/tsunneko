import Foundation
import TaskPriorityCore

/// What the guide remembers between bubbles: when each trigger and item last spoke, which lines
/// were used, and what the owner muted. The app keeps it in preferences.
public struct GuideMemory: Codable, Equatable, Sendable {
  var fired: [String: Date] = [:]
  /// Counts saved when a trigger fired, such as the inbox size, to tell when things got worse.
  var counts: [String: Int] = [:]
  var lineUsed: [String: Date] = [:]
  var bubbles: [Date] = []
  var mutedUntil: [GuideTrigger: Date] = [:]

  public init() {}

  /// "Not today" on a bubble: the trigger stays quiet until `date`, normally tomorrow morning.
  public mutating func mute(_ trigger: GuideTrigger, until date: Date) {
    mutedUntil[trigger] = date
  }

  mutating func prune(_ now: Date) {
    let fortnight = now.addingTimeInterval(-14 * 86400)
    fired = fired.filter { $0.value > fortnight }
    counts = counts.filter { fired[$0.key] != nil }
    lineUsed = lineUsed.filter { $0.value > fortnight }
    bubbles = bubbles.filter { $0 > now.addingTimeInterval(-86400) }
    mutedUntil = mutedUntil.filter { $0.value > now }
  }
}

/// Decides what the guide says, if anything. Pure apart from the random line choice: the same
/// snapshot, events, memory, time and random generator always give the same answer.
public struct GuideEngine: Sendable {
  public var pack: GuidePack
  /// Lines any mascot can say, pooled with the pack's own.
  public var generic: GuideLines
  public var settings: GuideSettings
  public var calendar: Calendar

  public init(
    pack: GuidePack, generic: GuideLines, settings: GuideSettings = GuideSettings(),
    calendar: Calendar
  ) {
    self.pack = pack
    self.generic = generic
    self.settings = settings
    self.calendar = calendar
  }

  struct Candidate {
    var trigger: GuideTrigger
    /// What the cooldown is kept against: the trigger, or the trigger and one item.
    var key: String
    var values: [String: String] = [:]
    var tags: Set<String> = []
    /// Counts to remember if this candidate speaks.
    var counts: [String: Int] = [:]
  }

  /// The bubble to show now, recording it in `memory`, or nil to stay quiet.
  ///
  /// Call it when the menu opens and after each action in the menu, with that action's `events`.
  /// A completion gets its own reaction; anything else speaks at most once per opening, and only
  /// the highest-priority trigger that is true and off cooldown speaks.
  public func decide(
    _ snapshot: GuideSnapshot, events: [GuideEvent] = [], memory: inout GuideMemory, now: Date
  ) -> GuideBubble? {
    var random = SystemRandomNumberGenerator()
    return decide(snapshot, events: events, memory: &memory, now: now, using: &random)
  }

  public func decide(
    _ snapshot: GuideSnapshot, events: [GuideEvent] = [], memory: inout GuideMemory, now: Date,
    using random: inout some RandomNumberGenerator
  ) -> GuideBubble? {
    memory.prune(now)
    let lastHour = memory.bubbles.filter { $0 > now.addingTimeInterval(-3600) }.count
    guard lastHour < settings.chattiness.hourlyCap,
      memory.bubbles.count < settings.chattiness.dailyCap
    else { return nil }
    let candidates = candidates(snapshot, events: events, memory: memory, now: now)
    for candidate in candidates where (memory.mutedUntil[candidate.trigger] ?? now) <= now {
      guard let line = line(for: candidate, memory: memory, now: now, using: &random) else {
        continue
      }
      memory.fired[candidate.key] = now
      memory.counts.merge(candidate.counts) { $1 }
      memory.lineUsed[line.id] = now
      memory.bubbles.append(now)
      return GuideBubble(
        trigger: candidate.trigger, lineID: line.id, text: line.filled(with: candidate.values),
        mood: line.mood)
    }
    return nil
  }

  /// What may speak, highest priority first: the latest event's reaction, then, once per
  /// opening and unless quiet, every unprompted trigger that is true and off cooldown.
  func candidates(
    _ snapshot: GuideSnapshot, events: [GuideEvent], memory: GuideMemory, now: Date
  ) -> [Candidate] {
    let rules = Rules(engine: self, snapshot: snapshot, memory: memory, now: now)
    var candidates = events.last.flatMap(rules.completion).map { [$0] } ?? []
    if settings.chattiness != .quiet,
      !memory.bubbles.contains(where: { $0 >= snapshot.menuOpenedAt })
    {
      candidates += rules.unprompted()
    }
    return candidates
  }

  /// A random line from the pack's and the generic lines for the candidate's trigger that were
  /// not used for 7 days; when all were used, the least recently used comes back.
  func line(
    for candidate: Candidate, memory: GuideMemory, now: Date,
    using random: inout some RandomNumberGenerator
  ) -> GuideLine? {
    let pool = eligible(pack.lines, for: candidate) + eligible(generic, for: candidate)
    let used = { (line: GuideLine) in memory.lineUsed[line.id] ?? .distantPast }
    let fresh = pool.filter { used($0) <= now.addingTimeInterval(-7 * 86400) }
    return fresh.randomElement(using: &random) ?? pool.min { used($0) < used($1) }
  }

  /// The lines for the candidate's trigger whose placeholders can all be filled and whose tags
  /// are all set.
  func eligible(_ lines: GuideLines, for candidate: Candidate) -> [GuideLine] {
    (lines[candidate.trigger] ?? []).filter { line in
      guard let placeholders = line.placeholders else { return false }
      return line.tags.isSubset(of: candidate.tags)
        && placeholders.isSubset(of: candidate.values.keys)
    }
  }
}

/// The trigger table from the "Mascot behaviour" design, for one snapshot.
private struct Rules {
  let engine: GuideEngine
  let snapshot: GuideSnapshot
  let memory: GuideMemory
  let now: Date

  typealias Candidate = GuideEngine.Candidate

  var calendar: Calendar { engine.calendar }

  func firedToday(_ key: String) -> Bool {
    memory.fired[key].map { calendar.isDate($0, inSameDayAs: now) } ?? false
  }

  func elapsed(since key: String) -> TimeInterval {
    now.timeIntervalSince(memory.fired[key] ?? .distantPast)
  }

  func number(_ value: Int) -> String { value.formatted() }

  func percent(_ value: Double) -> String {
    value.formatted(.percent.precision(.fractionLength(0)))
  }

  func dateTime(_ date: Date) -> String {
    date.formatted(
      Date.FormatStyle(
        date: .abbreviated, time: .shortened, calendar: calendar, timeZone: calendar.timeZone))
  }

  func time(_ date: Date) -> String {
    date.formatted(
      Date.FormatStyle(
        date: .omitted, time: .shortened, calendar: calendar, timeZone: calendar.timeZone))
  }

  func weekday(_ date: Date) -> String {
    date.formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.wide))
  }

  /// Every unprompted candidate, highest priority first. During a takeover only heads-ups speak.
  func unprompted() -> [Candidate] {
    let all =
      overdue() + headsUp() + rituals() + limits() + inbox() + starving() + freeGap()
      + idle() + endOfDay()
    return snapshot.commitmentInProgress ? all.filter { $0.trigger == .headsUp } : all
  }

  /// Once per item per day.
  func overdue() -> [Candidate] {
    let deadlines = snapshot.deadlinesPassed.sorted { $0.due < $1.due }.map {
      Candidate(
        trigger: .overdue, key: "overdue:\($0.task.id)",
        values: ["task": $0.task.title, "when": dateTime($0.due)], tags: ["deadline"])
    }
    let missed = snapshot.missedAppointments.map {
      Candidate(
        trigger: .overdue, key: "missed:\($0.task.id)",
        values: ["appointment": $0.task.title, "day": weekday($0.due)], tags: ["missed"])
    }
    return (deadlines + missed).filter { !firedToday($0.key) }
  }

  /// Once per commitment, cue or follow-up: a takeover within 15 minutes, a cue whose time came,
  /// a follow-up date reached.
  func headsUp() -> [Candidate] {
    var candidates: [Candidate] = []
    if let next = snapshot.nextCommitment, next.takeover > now,
      next.takeover <= now.addingTimeInterval(15 * 60)
    {
      var values = [
        "event": next.title,
        "minutes": number(Int((next.takeover.timeIntervalSince(now) / 60).rounded(.up))),
      ]
      values["travel"] = next.travelMinutes.map(number)
      candidates.append(
        Candidate(
          trigger: .headsUp, key: "headsUp:\(next.id)", values: values, tags: ["commitment"]))
    }
    for cue in snapshot.cuesDue {
      candidates.append(
        Candidate(
          trigger: .headsUp, key: "cue:\(cue.task.id):\(Int(cue.at.timeIntervalSince1970))",
          values: ["task": cue.task.title], tags: ["cue"]))
    }
    for followUp in snapshot.followUpsDue {
      var values = ["waiting": followUp.task.title]
      values["person"] = followUp.person
      candidates.append(
        Candidate(
          trigger: .headsUp,
          key: "followUp:\(followUp.task.id):\(Int(followUp.at.timeIntervalSince1970))",
          values: values, tags: ["followUp"]))
    }
    return candidates.filter { memory.fired[$0.key] == nil }
  }

  /// Once when the banner appears, and once more after half its expiry if still not done.
  func rituals() -> [Candidate] {
    snapshot.dueRituals.compactMap { ritual in
      guard snapshot.openScreen != .ritual(ritual.kind) else { return nil }
      let key = "ritual:\(ritual.kind.rawValue):\(Int(ritual.trigger.timeIntervalSince1970))"
      let times = memory.counts[key] ?? 0
      let halfway = ritual.trigger.addingTimeInterval(ritual.expiryHours * 3600 / 2)
      guard times == 0 || (times == 1 && now >= halfway) else { return nil }
      var values: [String: String] = [:]
      if ritual.kind == .weeklyReview, snapshot.doneThisWeek > 0 {
        values["done"] = number(snapshot.doneThisWeek)
      }
      return Candidate(
        trigger: .ritualDue, key: key, values: values, tags: [ritual.kind.rawValue],
        counts: [key: times + 1])
    }
  }

  /// Once per kind of warning per day; again sooner only when the count went up.
  func limits() -> [Candidate] {
    if case .ritual(let kind) = snapshot.openScreen, kind == .weeklyReview || kind == .annualReview
    {
      return []
    }
    var candidates: [(Candidate, Int)] = []
    var hoursWarned = false
    for warning in snapshot.limitWarnings {
      switch warning {
      case .goals(let areaID, let count, let limit):
        var values = ["goals": number(count), "limit": number(limit)]
        values["area"] = snapshot.areaNames[areaID]
        candidates.append(
          (
            Candidate(
              trigger: .overLimit, key: "limit:goals:\(areaID)", values: values, tags: ["goals"]),
            count
          ))
      case .activeProjects(let kind, let count, let limit):
        let values = [
          "projects": number(count), "kind": kind == .work ? "work" : "personal",
          "limit": number(limit),
        ]
        candidates.append(
          (
            Candidate(
              trigger: .overLimit, key: "limit:projects:\(kind.rawValue)", values: values,
              tags: ["projects"]), count
          ))
      case .plannedHours(let load, _):
        hoursWarned = true
        candidates.append(hours(load))
      case .dailyPlan(let count, let limit):
        let values = ["tasks": number(count), "limit": number(limit)]
        candidates.append(
          (
            Candidate(trigger: .overLimit, key: "limit:plan", values: values, tags: ["plan"]),
            count
          ))
      }
    }
    // Capacity's amber level (Q14) warns before the limit does.
    if !hoursWarned, let load = snapshot.capacityLoad, load > 0.85 {
      candidates.append(hours(load))
    }
    return candidates.compactMap { candidate, count in
      if firedToday(candidate.key), count <= memory.counts[candidate.key] ?? 0 { return nil }
      var candidate = candidate
      candidate.counts = [candidate.key: count]
      return candidate
    }
  }

  /// Planned hours, counted in steps of 10% so a small rise doesn't speak again.
  /// A week with no capacity has an infinite load: then no percent is filled, so a line without
  /// a number speaks.
  func hours(_ load: Double) -> (Candidate, Int) {
    guard load.isFinite else {
      return (Candidate(trigger: .overLimit, key: "limit:hours", tags: ["hours"]), Int.max)
    }
    return (
      Candidate(
        trigger: .overLimit, key: "limit:hours", values: ["percent": percent(load)],
        tags: ["hours"]),
      Int(load * 10)
    )
  }

  /// At the item or age threshold; then every 4 hours at most, and only once 5 more items
  /// arrived or on a new day.
  func inbox() -> [Candidate] {
    if snapshot.openScreen == .inbox || snapshot.openScreen == .ritual(.weeklyReview) { return [] }
    let age = snapshot.oldestInboxItem.map { now.timeIntervalSince($0) } ?? 0
    let tooOld = age > Double(engine.settings.inboxDays) * 86400
    let count = snapshot.inboxCount
    guard count >= engine.settings.inboxItems || tooOld else { return [] }
    if memory.fired["inbox"] != nil {
      let grew = count >= (memory.counts["inbox"] ?? 0) + 5
      guard elapsed(since: "inbox") >= 4 * 3600, grew || !firedToday("inbox") else { return [] }
    }
    var values = ["count": number(count)]
    if tooOld { values["days"] = number(Int(age / 86400)) }
    return [
      Candidate(trigger: .inboxGrowing, key: "inbox", values: values, counts: ["inbox": count])
    ]
  }

  /// Once per project per day; work projects only during work hours.
  func starving() -> [Candidate] {
    snapshot.starving.compactMap { project in
      let key = "starving:\(project.projectID)"
      guard !(project.isWork && !snapshot.isWorkTime), !firedToday(key) else { return nil }
      var values = ["project": project.name]
      if let days = project.unseenDays {
        values["days"] = number(days)
      } else {
        values["share"] = percent(project.share)
        if let other = snapshot.pick?.projectName, other != project.name { values["other"] = other }
      }
      return Candidate(trigger: .projectStarving, key: key, values: values)
    }
  }

  /// A gap of 45 minutes or more that the pick fits; every 2 hours at most, during work hours
  /// unless the pick is free time.
  func freeGap() -> [Candidate] {
    guard let gap = snapshot.minutesUntilTakeover, gap >= 45, let pick = snapshot.pick,
      let likely = pick.likelyMinutes, likely <= gap, snapshot.isWorkTime || pick.isFreeTime,
      elapsed(since: "gap") >= 2 * 3600
    else { return [] }
    var values = ["minutes": number(gap), "task": pick.task.title]
    values["event"] = snapshot.nextCommitment?.title
    var tags: Set<String> = []
    if gap < 60 { tags.insert("short") }
    if gap >= 120 { tags.insert("long") }
    return [Candidate(trigger: .freeGap, key: "gap", values: values, tags: tags)]
  }

  /// During work hours: a task snoozed three times, or nothing done for 3 hours of work time.
  /// Every 3 hours at most.
  func idle() -> [Candidate] {
    guard snapshot.isWorkTime, elapsed(since: "idle") >= 3 * 3600 else { return [] }
    if let task = snapshot.repeatedlySnoozed {
      return [
        Candidate(trigger: .idle, key: "idle", values: ["task": task.title], tags: ["snoozed"])
      ]
    }
    guard let workStart = snapshot.workHoursToday?.start else { return [] }
    let since = max(snapshot.lastActivity ?? workStart, workStart)
    let hours = Int(now.timeIntervalSince(since) / 3600)
    guard hours >= 3 else { return [] }
    var values = ["hours": number(hours)]
    values["task"] = snapshot.pick?.task.title
    return [Candidate(trigger: .idle, key: "idle", values: values, tags: ["idle"])]
  }

  /// The first opening after work hours end on a work day, unless Shutdown already spoke today.
  func endOfDay() -> [Candidate] {
    guard let hours = snapshot.workHoursToday, now >= hours.end,
      calendar.isDate(now, inSameDayAs: hours.end), !firedToday("endOfDay"),
      !memory.fired.contains(where: {
        $0.key.hasPrefix("ritual:shutdown:") && calendar.isDate($0.value, inSameDayAs: now)
      })
    else { return [] }
    var values = ["time": time(now)]
    var tags: Set<String> = []
    if snapshot.doneToday > 0 { values["done"] = number(snapshot.doneToday) }
    if snapshot.doneToday == 0 { tags.insert("nothingDone") }
    if snapshot.doneToday >= 3 { tags.insert("goodDay") }
    return [Candidate(trigger: .endOfDay, key: "endOfDay", values: values, tags: tags)]
  }

  /// A spoken line at most every 10 minutes, except the 3rd and 5th task of the day.
  func completion(_ event: GuideEvent) -> Candidate? {
    guard case .completed(_, let createdAt, let estimate, let worked) = event else {
      return nil
    }
    let milestone = snapshot.doneToday == 3 || snapshot.doneToday == 5
    guard milestone || elapsed(since: "completed") >= 10 * 60 else { return nil }
    var candidate = Candidate(trigger: .taskCompleted, key: "completed")
    if milestone {
      candidate.tags = ["milestone"]
      candidate.values["done"] = number(snapshot.doneToday)
    }
    if now.timeIntervalSince(createdAt) >= 2 * 86400 {
      candidate.values["weekday"] = weekday(createdAt)
    }
    if let worked, let estimate, (estimate.min...estimate.max).contains(worked) {
      candidate.values["minutes"] = number(worked)
    }
    return candidate
  }
}
