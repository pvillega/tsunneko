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
  /// The most items the inbox held since it was last empty.
  var inboxPeak: Int?
  /// Unlocks not remarked on yet, oldest first.
  var achievements: [Queued] = []
  /// When each praise bubble for an achievement spoke, for the daily limit.
  var praiseSpoken: [Date] = []
  /// When each achievement bubble spoke. They count toward the caps but leave an opening its
  /// unprompted remark.
  var achievementBubbles: [Date] = []

  struct Queued: Codable, Equatable, Sendable {
    var achievement: GuideAchievement
    var at: Date
  }

  public init() {}

  /// Missing keys start empty, so a memory saved by an older build still loads.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    fired = try container.decodeIfPresent([String: Date].self, forKey: .fired) ?? [:]
    counts = try container.decodeIfPresent([String: Int].self, forKey: .counts) ?? [:]
    lineUsed = try container.decodeIfPresent([String: Date].self, forKey: .lineUsed) ?? [:]
    bubbles = try container.decodeIfPresent([Date].self, forKey: .bubbles) ?? []
    mutedUntil =
      try container.decodeIfPresent([GuideTrigger: Date].self, forKey: .mutedUntil) ?? [:]
    inboxPeak = try container.decodeIfPresent(Int.self, forKey: .inboxPeak)
    achievements = try container.decodeIfPresent([Queued].self, forKey: .achievements) ?? []
    praiseSpoken = try container.decodeIfPresent([Date].self, forKey: .praiseSpoken) ?? []
    achievementBubbles =
      try container.decodeIfPresent([Date].self, forKey: .achievementBubbles) ?? []
  }

  /// Keeps an unlock for the guide's next chance to speak, unless it is already waiting or was
  /// remarked on.
  public mutating func queue(_ achievement: GuideAchievement, at date: Date) {
    guard fired["achievement:\(achievement.id)"] == nil,
      !achievements.contains(where: { $0.achievement.id == achievement.id })
    else { return }
    achievements.append(Queued(achievement: achievement, at: date))
  }

  /// Achievements turned off: unlocks waiting to be remarked on are dropped.
  public mutating func dropQueuedAchievements() {
    achievements = []
  }

  mutating func queue(_ events: [GuideEvent], at date: Date) {
    for case .achievementUnlocked(let id, let name, let adoration) in events {
      queue(GuideAchievement(id: id, name: name, adoration: adoration), at: date)
    }
  }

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
    // Praise waits 7 days; adoration 60, so it is never lost to a holiday.
    achievements = achievements.filter {
      $0.at > now.addingTimeInterval(-($0.achievement.adoration ? 60 : 7) * 86400)
    }
    praiseSpoken = praiseSpoken.filter { $0 > now.addingTimeInterval(-2 * 86400) }
    achievementBubbles = achievementBubbles.filter { $0 > now.addingTimeInterval(-86400) }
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
    /// Other cooldowns that start when this candidate speaks.
    var alsoFires: [String] = []
    /// Queued achievements this candidate remarks on, which leave the queue when it speaks.
    var achievements: [String] = []
    /// An achievement bubble that counts toward the 3 praise bubbles a day.
    var praise = false
  }

  /// Praise bubbles for achievements a day; unlocks past it unlock in silence.
  static let praisePerDay = 3

  /// The bubble to show now, recording it in `memory`, or nil to stay quiet.
  ///
  /// Call it when the menu opens and after each action in the menu, with that action's `events`.
  /// A completion gets its own reaction; anything else speaks at most once per opening, and only
  /// the highest-priority trigger that is true and off cooldown speaks.
  public func decide(
    _ snapshot: GuideSnapshot, events: [GuideEvent] = [], memory: inout GuideMemory, now: Date,
    action: String? = nil, shown: GuideBubble? = nil
  ) -> GuideBubble? {
    var random = SystemRandomNumberGenerator()
    return decide(
      snapshot, events: events, memory: &memory, now: now, action: action, shown: shown,
      using: &random)
  }

  /// `action` names the owner's action these events or unlocks come from, such as a Done's
  /// completion id, and `shown` is the bubble on screen. One action gets one bubble, counted
  /// once: an unlock replaces the same action's Done reaction, which stops counting toward the
  /// caps, and a Done whose unlock already spoke says nothing. Bubbles from other actions, or
  /// with no action, keep their place in the count.
  public func decide(
    _ snapshot: GuideSnapshot, events: [GuideEvent] = [], memory: inout GuideMemory, now: Date,
    action: String? = nil, shown: GuideBubble? = nil,
    using random: inout some RandomNumberGenerator
  ) -> GuideBubble? {
    memory.prune(now)
    queue(events, in: &memory, now: now)
    defer {
      memory.inboxPeak =
        snapshot.inboxCount == 0 ? nil : max(memory.inboxPeak ?? 0, snapshot.inboxCount)
    }
    let sameAction = action != nil && shown?.action == action
    if sameAction, shown?.trigger == .achievementUnlocked { return nil }
    let canReplace =
      sameAction && [.taskCompleted, .statsMilestone].contains(shown?.trigger)
      && !memory.bubbles.isEmpty
    let lastHour = memory.bubbles.filter { $0 > now.addingTimeInterval(-3600) }.count
    let today = memory.bubbles.count
    let underCaps = { (freed: Int) in
      lastHour - freed < settings.chattiness.hourlyCap
        && today - freed < settings.chattiness.dailyCap
    }
    guard underCaps(canReplace ? 1 : 0) else { return nil }
    let candidates = candidates(snapshot, events: events, memory: memory, now: now)
    for candidate in candidates where (memory.mutedUntil[candidate.trigger] ?? now) <= now {
      let replaces = canReplace && candidate.trigger == .achievementUnlocked
      guard replaces || underCaps(0),
        let line = line(for: candidate, memory: memory, now: now, using: &random)
      else { continue }
      for key in [candidate.key] + candidate.alsoFires { memory.fired[key] = now }
      memory.counts.merge(candidate.counts) { $1 }
      memory.lineUsed[line.id] = now
      // The Done reaction on screen is the latest bubble; the unlock takes its place.
      if replaces { memory.bubbles.removeLast() }
      memory.bubbles.append(now)
      memory.achievements.removeAll { candidate.achievements.contains($0.achievement.id) }
      if candidate.praise { memory.praiseSpoken.append(now) }
      if candidate.trigger == .achievementUnlocked { memory.achievementBubbles.append(now) }
      return GuideBubble(
        trigger: candidate.trigger, lineID: line.id, text: line.filled(with: candidate.values),
        mood: line.mood, action: action, achievement: candidate.achievements.first,
        adoration: line.tags.contains("adoration"))
    }
    return nil
  }

  /// What may speak, highest priority first: queued achievements (outranked only by heads-ups),
  /// the latest event's reaction (when quiet, only reactions to Done), then, once per opening and
  /// unless quiet, every unprompted trigger that is true and off cooldown.
  func candidates(
    _ snapshot: GuideSnapshot, events: [GuideEvent], memory: GuideMemory, now: Date
  ) -> [Candidate] {
    var memory = memory
    queue(events, in: &memory, now: now)
    let rules = Rules(engine: self, snapshot: snapshot, memory: memory, now: now)
    var unprompted: [Candidate] = []
    // Achievement bubbles don't use up the opening's one unprompted remark.
    let since = { (dates: [Date]) in dates.filter { $0 >= snapshot.menuOpenedAt }.count }
    if settings.chattiness != .quiet,
      since(memory.bubbles) <= since(memory.achievementBubbles)
    {
      unprompted = rules.unprompted()
    }
    var candidates: [Candidate] = []
    if let achievement = rules.achievement() {
      candidates = unprompted.filter { $0.trigger == .headsUp } + [achievement]
      unprompted.removeAll { $0.trigger == .headsUp }
    }
    let reaction = events.last {
      if case .achievementUnlocked = $0 { return false }
      return true
    }
    candidates += reaction.map(rules.reaction) ?? []
    if settings.chattiness == .quiet {
      candidates = candidates.filter { [.taskCompleted, .statsMilestone].contains($0.trigger) }
    }
    return candidates + unprompted
  }

  /// Adds the events' unlocks to the queue. Once 3 praise bubbles spoke today, waiting and new
  /// praise is dropped in silence; adoration still waits.
  func queue(_ events: [GuideEvent], in memory: inout GuideMemory, now: Date) {
    memory.queue(events, at: now)
    if memory.praiseSpoken.filter({ calendar.isDate($0, inSameDayAs: now) }).count
      >= Self.praisePerDay
    {
      memory.achievements.removeAll { !$0.achievement.adoration }
    }
  }

  /// A random line from the pack's and the generic lines for the candidate's trigger that were
  /// not used for 7 days; when all were used, the least recently used comes back. An
  /// achievement's `several` or `adoration` lines win over its plain ones while there are any. A
  /// mascot without adoration lines falls back to its own praise, never the shared lines.
  func line(
    for candidate: Candidate, memory: GuideMemory, now: Date,
    using random: inout some RandomNumberGenerator
  ) -> GuideLine? {
    var pool = eligible(pack.lines, for: candidate) + eligible(generic, for: candidate)
    if candidate.trigger == .achievementUnlocked {
      let tagged = pool.filter { !$0.tags.isEmpty }
      if !tagged.isEmpty {
        pool = tagged
      } else if candidate.tags.contains("adoration") {
        pool = eligible(pack.lines, for: candidate)
      }
    }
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
      overdue() + headsUp() + streaksSafe() + welcomeBack() + rituals() + limits() + inbox()
      + starving() + weekRecap() + freeGap() + idle() + endOfDay()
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
        ($0.key.hasPrefix("ritual:shutdown:") || $0.key == "ritualDone:shutdown")
          && calendar.isDate($0.value, inSameDayAs: now)
      })
    else { return [] }
    var values = ["time": time(now)]
    var tags: Set<String> = []
    if snapshot.doneToday > 0 { values["done"] = number(snapshot.doneToday) }
    if snapshot.doneToday == 0 { tags.insert("nothingDone") }
    if snapshot.doneToday >= 3 { tags.insert("goodDay") }
    return [Candidate(trigger: .endOfDay, key: "endOfDay", values: values, tags: tags)]
  }

  /// What an action says, highest priority first. Each reaction has its own cooldown.
  func reaction(_ event: GuideEvent) -> [Candidate] {
    switch event {
    case .completed:
      return [statsMilestone(), completion(event)].compactMap { $0 }
    case .achievementUnlocked:
      // Unlocks speak from the queue; see `achievement()`.
      return []
    case .ritualFinished(let kind, let skipped):
      let key = "\(skipped ? "ritualSkipped" : "ritualDone"):\(kind.rawValue)"
      guard !firedToday(key) else { return [] }
      var values: [String: String] = [:]
      if kind == .shutdown, snapshot.doneToday > 0 { values["done"] = number(snapshot.doneToday) }
      if kind == .weeklyReview, snapshot.doneThisWeek > 0 {
        values["done"] = number(snapshot.doneThisWeek)
      }
      var tags: Set<String> = [kind.rawValue]
      tags.insert(skipped ? "skipped" : "finished")
      return [Candidate(trigger: .ritualFinished, key: key, values: values, tags: tags)]
    case .goalClosed(let id, let name, let achieved):
      let key = "goalClosed:\(id)"
      guard !firedToday(key) else { return [] }
      return [
        Candidate(
          trigger: .goalClosed, key: key, values: ["goal": name],
          tags: [achieved ? "achieved" : "dropped"])
      ]
    case .goalCheckedIn(let name, let rating):
      guard elapsed(since: "goalCheckedIn") >= 30 * 60 else { return [] }
      return [
        Candidate(
          trigger: .goalCheckedIn, key: "goalCheckedIn", values: ["goal": name],
          tags: [rating.rawValue])
      ]
    case .clarified:
      let peak = memory.inboxPeak ?? 0
      guard snapshot.inboxCount == 0, peak >= 5, !firedToday("inboxCleared") else { return [] }
      return [
        Candidate(trigger: .inboxCleared, key: "inboxCleared", values: ["count": number(peak)])
      ]
    case .swapped(let projectID, let name):
      let key = "swapped:\(projectID)"
      guard !firedToday(key) else { return [] }
      return [Candidate(trigger: .projectSwapped, key: key, values: ["project": name])]
    case .dropped(let task, let createdAt):
      let age = now.timeIntervalSince(createdAt)
      guard age >= 14 * 86400, elapsed(since: "dropped") >= 3600 else { return [] }
      return [
        Candidate(
          trigger: .taskDropped, key: "dropped",
          values: ["task": task.title, "days": number(Int(age / 86400))])
      ]
    }
  }

  /// One bubble for what the queue holds, waiting during a takeover. The oldest adoration
  /// unlock speaks alone, one per opening, and covers the praise waiting with it. Otherwise one
  /// praise unlock speaks its line, and two or more one `several` line.
  func achievement() -> Candidate? {
    let queued = memory.achievements.map(\.achievement)
    guard !snapshot.commitmentInProgress, let first = queued.first else { return nil }
    let praise = queued.filter { !$0.adoration }
    let keys = { (achievements: [GuideAchievement]) in achievements.map { "achievement:\($0.id)" } }
    if let adoration = queued.first(where: \.adoration) {
      if let last = memory.fired["adoration"], last >= snapshot.menuOpenedAt { return nil }
      return Candidate(
        trigger: .achievementUnlocked, key: "achievement:\(adoration.id)",
        values: ["achievement": adoration.name], tags: ["adoration"],
        alsoFires: ["adoration"] + keys(praise),
        achievements: ([adoration] + praise).map(\.id))
    }
    var candidate = Candidate(
      trigger: .achievementUnlocked, key: "achievement:\(first.id)",
      values: ["achievement": first.name], alsoFires: keys(Array(praise.dropFirst())),
      achievements: praise.map(\.id), praise: true)
    if praise.count > 1 {
      candidate.tags = ["several"]
      candidate.values["count"] = number(praise.count)
    }
    return candidate
  }

  static let totalMilestones = [10, 25, 50, 100, 250, 500, 1000, 2500, 5000]
  static let streakMilestones = [3, 5, 10, 20, 30, 50, 100]

  /// A Done that reaches a count worth a remark: the total, the work-day streak, a best week
  /// (10 or more) or a best day (5 or more). Each total and streak speaks once; the records at
  /// most once a day. It replaces the plain completion remark, which it also holds off for
  /// 10 minutes.
  func statsMilestone() -> Candidate? {
    let stats = snapshot.stats
    guard snapshot.doneToday > 0 else { return nil }
    func candidate(_ key: String, _ tag: String, _ values: [String: String], daily: Bool = false)
      -> Candidate?
    {
      guard daily ? !firedToday(key) : memory.fired[key] == nil else { return nil }
      return Candidate(
        trigger: .statsMilestone, key: key, values: values, tags: [tag], alsoFires: ["completed"])
    }
    // A total milestone outranks the streak, even once it has spoken. A milestone that has
    // already spoken leaves the records their turn.
    if Self.totalMilestones.contains(stats.doneTotal) {
      if let candidate = candidate(
        "stats:total:\(stats.doneTotal)", "total", ["count": number(stats.doneTotal)])
      {
        return candidate
      }
    } else if Self.streakMilestones.contains(stats.streakDays),
      let candidate = candidate(
        "stats:streak:\(stats.streakDays)", "streak", ["days": number(stats.streakDays)])
    {
      return candidate
    }
    if snapshot.doneThisWeek >= 10, snapshot.doneThisWeek > stats.bestWeekBefore,
      let candidate = candidate(
        "stats:weekRecord", "weekRecord", ["count": number(snapshot.doneThisWeek)], daily: true)
    {
      return candidate
    }
    if snapshot.doneToday >= 5, snapshot.doneToday > stats.bestDayBefore {
      return candidate(
        "stats:dayRecord", "dayRecord", ["count": number(snapshot.doneToday)], daily: true)
    }
    return nil
  }

  /// On the last work day before days off, while a streak they pause is running: once a day, at
  /// the first opening that no missed item or heads-up takes.
  func streaksSafe() -> [Candidate] {
    guard snapshot.streaksPauseNext, !firedToday("streaksSafe") else { return [] }
    return [Candidate(trigger: .streaksSafe, key: "streaksSafe")]
  }

  /// When the menu was last opened at least 3 days ago. Once a day.
  func welcomeBack() -> [Candidate] {
    guard let days = snapshot.daysAway, days >= 3, !firedToday("welcomeBack") else { return [] }
    var values = ["days": number(days)]
    values["task"] = snapshot.pick?.task.title
    var tags: Set<String> = []
    if days >= 7 { tags.insert("long") }
    if !snapshot.deadlinesPassed.isEmpty || !snapshot.missedAppointments.isEmpty {
      tags.insert("backlog")
    }
    return [Candidate(trigger: .welcomeBack, key: "welcomeBack", values: values, tags: tags)]
  }

  /// The first opening of a week on a work day, once a week, when last week or the one before had
  /// a Done. Only one empty week is remarked on, not every week of a long break.
  func weekRecap() -> [Candidate] {
    let stats = snapshot.stats
    guard snapshot.workHoursToday != nil,
      stats.doneLastWeek > 0 || stats.doneWeekBeforeLast > 0,
      !(memory.fired["weekRecap"].map {
        calendar.isDate($0, equalTo: now, toGranularity: .weekOfYear)
      } ?? false)
    else { return [] }
    var values: [String: String] = [:]
    var tags: Set<String> = []
    if stats.doneLastWeek == 0 {
      tags.insert("quiet")
    } else {
      values["done"] = number(stats.doneLastWeek)
      if stats.doneLastWeek > stats.doneWeekBeforeLast { tags.insert("better") }
      if stats.doneLastWeek >= 3, stats.doneLastWeek > stats.bestWeekBeforeLast {
        tags.insert("record")
      }
    }
    if stats.doneWeekBeforeLast > 0 { values["before"] = number(stats.doneWeekBeforeLast) }
    return [Candidate(trigger: .weekRecap, key: "weekRecap", values: values, tags: tags)]
  }

  /// A spoken line at most every 10 minutes, except the 3rd and 5th task of the day.
  func completion(_ event: GuideEvent) -> Candidate? {
    guard case .completed(_, let createdAt, let estimate, let worked) = event else {
      return nil
    }
    let milestone = snapshot.doneToday == 3 || snapshot.doneToday == 5
    guard milestone || elapsed(since: "completed") >= 10 * 60 else { return nil }
    var candidate = Candidate(trigger: .taskCompleted, key: "completed")
    if snapshot.doneToday == 1 { candidate.tags.insert("firstOfDay") }
    if snapshot.nowIsEmpty { candidate.tags.insert("clear") }
    if milestone {
      candidate.tags.insert("milestone")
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
