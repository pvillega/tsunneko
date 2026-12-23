import Foundation

// Achievements: badges recomputed from the dated event log after each commit (the
// "Independent achievement review" design). Everything here is pure, so the same records give the
// same earned dates live, after a restart and on backfill; the store keeps the permanent ledger.

/// The gallery's groups. The last three are hidden until earned.
public enum AchievementGroup: String, CaseIterable, Sendable {
  case rituals, tasks, projects, goals, surprises, cameos, seasonal

  public var isHidden: Bool { self == .surprises || self == .cameos || self == .seasonal }
}

/// Where a badge's reliable evidence starts, so the gallery can say when counting began.
public enum AchievementCoverage: String, Sendable {
  /// Every row of the log since it began.
  case log
  /// Only rows with a recorded UTC offset: the badge depends on the local day or clock.
  case localTime
  /// Only rows recorded since the achievement evidence was added (`evidenceSince`).
  case evidence
}

/// One badge family. Earning a higher tier changes the coin's rim, never its mascot.
public struct AchievementBadge: Hashable, Sendable {
  /// Stable lower-kebab-case English ID, without apostrophes. Never renamed or reused.
  public let id: String
  /// The English title, as the catalogue names it.
  public let title: String
  public let group: AchievementGroup
  /// The fixed mascot on every tier: a guide pack ID, or an art-only subject.
  public let mascot: String
  /// Cumulative milestones, ascending; `[1]` for a one-off.
  public let thresholds: [Int]
  public let coverage: AchievementCoverage

  public var isHidden: Bool { group.isHidden }
  /// The rule that awards it, kept with each award. Bump when the rule changes meaning.
  public var rule: String { "\(id)@1" }
}

public enum AchievementCatalog {
  static func badge(
    _ id: String, _ title: String, _ group: AchievementGroup, _ mascot: String,
    _ thresholds: [Int] = [1], _ coverage: AchievementCoverage = .log
  ) -> AchievementBadge {
    AchievementBadge(
      id: id, title: title, group: group, mascot: mascot, thresholds: thresholds,
      coverage: coverage)
  }

  /// The 38 launch badges (23 visible, 15 hidden) and their 76 milestones, in gallery order.
  public static let all: [AchievementBadge] = [
    badge("first-light", "First Light", .rituals, "cockatiel", [1, 10, 50, 150], .localTime),
    badge("lights-out", "Lights Out", .rituals, "hedgehog", [1, 10, 50, 150], .localTime),
    badge("bookends", "Bookends", .rituals, "penguin", [3, 20, 60, 100], .localTime),
    badge("sunday-best", "Sunday Best", .rituals, "owl", [1, 4, 12, 26, 52], .localTime),
    badge("year-in-review", "Year in Review", .rituals, "tsunneko", [1, 3, 5], .localTime),
    badge("full-house", "Full House", .rituals, "octopus"),

    badge("change-of-plan", "Change of Plan", .tasks, "crocodile"),
    badge("second-wind", "Second Wind", .tasks, "gecko", [1, 5, 20]),
    badge("got-it", "Got It", .tasks, "bee", [1, 5, 20]),
    badge("seeing-double", "Seeing Double", .tasks, "ladybug"),
    badge(
      "getting-things-done", "Getting Things Done", .tasks, "ladybug",
      [10, 50, 100, 250, 500, 1000, 2500, 5000]),
    badge("follow-through", "Follow Through", .tasks, "bee"),
    badge("plot-twist", "Plot Twist", .tasks, "tsunneko-purple"),
    badge("inbox-zero", "Inbox Zero", .tasks, "raccoon", [1, 10, 50, 100], .evidence),

    badge("back-in-orbit", "Back in Orbit", .projects, "axolotl", [1], .evidence),
    badge("ship-it", "Ship It", .projects, "tsunneko-turquoise", [1, 5, 20], .evidence),

    badge("north-star", "North Star", .goals, "tsunneko-blue"),
    badge("dear-future-me", "Dear Future Me", .goals, "bunny"),
    badge("honest-paws", "Honest Paws", .goals, "pufferfish", [1, 5, 15, 50], .localTime),
    badge("still-here", "Still Here", .goals, "axolotl", [3, 12, 26], .localTime),
    badge("closing-the-loop", "Closing the Loop", .goals, "tsunneko", [1], .localTime),
    badge("graceful-exit", "Graceful Exit", .goals, "tsunneko-white", [1], .evidence),
    badge("achieved", "Achieved", .goals, "tsunneko-yellow", [1, 3, 10], .evidence),

    badge("russian-dolls", "Russian Dolls", .surprises, "tsunneko-nesting"),
    badge("time-capsule", "Time Capsule", .surprises, "tsunneko-autumn"),
    badge("passing-the-torch", "Passing the Torch", .surprises, "tsunneko-graduation"),
    badge("the-cat-came-back", "The Cat Came Back", .surprises, "tsunneko"),
    badge("make-a-wish", "Make a Wish", .surprises, "tsunneko-birthday", [1], .localTime),
    badge("black-cat", "Black Cat", .surprises, "tsunneko-black", [1], .localTime),
    badge("leap-cat", "Leap Cat", .surprises, "tsunneko-spring", [1], .localTime),

    badge("rascals-keep-pile", "Rascal’s Keep Pile", .cameos, "raccoon"),
    badge("kitsus-plan-b", "Kitsu’s Plan B", .cameos, "fox", [1], .localTime),
    badge("kames-long-swim", "Kame’s Long Swim", .cameos, "turtle"),
    badge("yorus-night-shift", "Yoru’s Night Shift", .cameos, "bat", [1], .localTime),

    badge("hexs-necromancy", "Hex’s Necromancy", .seasonal, "tsunneko-halloween", [1], .localTime),
    badge(
      "noels-out-of-office", "Noel’s Out of Office", .seasonal, "tsunneko-christmas", [1],
      .localTime),
    badge(
      "kiras-small-print", "Kira’s Small Print", .seasonal, "tsunneko-newyear", [1], .localTime),
    badge(
      "kokoros-secret-admirer", "Kokoro’s Secret Admirer", .seasonal, "tsunneko-valentine", [1],
      .localTime),
  ]

  public static func badge(_ id: String) -> AchievementBadge? { all.first { $0.id == id } }

  /// The one award a burst should react to: a hidden surprise first, then the highest tier.
  /// The others still show in the gallery.
  public static func leading(_ awards: [AchievementCrossing]) -> AchievementCrossing? {
    let order = Dictionary(uniqueKeysWithValues: all.enumerated().map { ($1.id, $0) })
    return awards.min { a, b in
      let ha = badge(a.badgeID)?.isHidden ?? false
      let hb = badge(b.badgeID)?.isHidden ?? false
      if ha != hb { return ha }
      if a.tier != b.tier { return a.tier > b.tier }
      return (order[a.badgeID] ?? .max) < (order[b.badgeID] ?? .max)
    }
  }
}

/// One dated fact from the log, as the evaluator reads it.
public struct AchievementEvent: Hashable, Sendable {
  public enum Kind: Hashable, Sendable {
    /// A task completion. `occurrence` names a routine's occurrence (its due date), "" for a task
    /// without one, nil when not recorded. `timeKnown` is false when the time is a sync's.
    case done(occurrence: String?, timeKnown: Bool)
    case dropped
    /// A merge: this task (the duplicate) was dropped into `into`. Also a drop.
    case merged(into: UUID)
    /// A done or drop undone; it cancels the task's latest done or drop.
    case reopened
    case statusChanged(from: TaskItem.Status, to: TaskItem.Status)
    /// Swap to this project.
    case swapped
    /// Clarifying took the inbox from nonempty to empty.
    case inboxCleared
    /// Recorded work brought this project out of starvation; the event is the work.
    case projectRecovered
    case projectStatus(to: Project.Status)
    case goalStatus(to: Goal.Status)
    /// A goal saved for the first time; the offset is known only when it was recorded.
    case goalCreated
    case ritualDone(Ritual.Kind)
    case ritualSkipped(Ritual.Kind)
    case checkIn(hasNote: Bool)
  }

  public var kind: Kind
  /// The source row, such as `history:<uuid>`, kept with an award as its crossing event.
  public var evidence: String
  public var at: Date
  /// Seconds from UTC where it happened; nil for rows written before offsets were recorded.
  public var utcOffset: Int?
  public var taskID: UUID?
  public var projectID: UUID?
  public var goalID: UUID?

  public init(
    _ kind: Kind, evidence: String, at: Date, utcOffset: Int?, taskID: UUID? = nil,
    projectID: UUID? = nil, goalID: UUID? = nil
  ) {
    self.kind = kind
    self.evidence = evidence
    self.at = at
    self.utcOffset = utcOffset
    self.taskID = taskID
    self.projectID = projectID
    self.goalID = goalID
  }

  /// The local day, only when the offset was recorded: a migration default doesn't prove it.
  var day: LocalDay? {
    utcOffset.map { LocalDay(at, utcOffset: $0, timeZone: TimeZone(secondsFromGMT: 0)!) }
  }

  /// Hour and minute on the local clock, only when the offset was recorded.
  var clock: (hour: Int, minute: Int)? {
    guard let utcOffset else { return nil }
    let seconds = Int((at.timeIntervalSince1970 + Double(utcOffset)).rounded(.down))
    let ofDay = ((seconds % 86400) + 86400) % 86400
    return (ofDay / 3600, ofDay % 3600 / 60)
  }
}

/// The event that first reached one tier of one badge.
public struct AchievementCrossing: Hashable, Sendable {
  public var badgeID: String
  /// 1 for the first threshold.
  public var tier: Int
  public var threshold: Int
  public var at: Date
  public var utcOffset: Int?
  public var evidence: String

  public init(
    badgeID: String, tier: Int, threshold: Int, at: Date, utcOffset: Int?, evidence: String
  ) {
    self.badgeID = badgeID
    self.tier = tier
    self.threshold = threshold
    self.at = at
    self.utcOffset = utcOffset
    self.evidence = evidence
  }
}

public struct AchievementEvaluation: Sendable {
  /// Every tier reached, in the order they were reached.
  public var crossings: [AchievementCrossing] = []
  /// Each badge's count now. It can fall, as when a reopen cancels a completion; earned tiers stay.
  public var progress: [String: Int] = [:]
}

/// Replays the log in event order and reports where each tier was first reached.
public struct AchievementEvaluator: Sendable {
  public var calendar: StatsCalendar

  public init(calendar: StatsCalendar) { self.calendar = calendar }

  public static let year: TimeInterval = 365 * 24 * 3600

  public func evaluate(_ events: [AchievementEvent]) -> AchievementEvaluation {
    var state = Replay(calendar: calendar)
    let ordered = events.enumerated().sorted {
      ($0.element.at, $0.offset) < ($1.element.at, $1.offset)
    }
    for (_, event) in ordered { state.apply(event) }
    for badge in AchievementCatalog.all where state.result.progress[badge.id] == nil {
      state.result.progress[badge.id] = 0
    }
    return state.result
  }
}

private struct Replay {
  let calendar: StatsCalendar
  var result = AchievementEvaluation()
  var crossed = Set<String>()
  var sets: [String: Set<String>] = [:]

  init(calendar: StatsCalendar) { self.calendar = calendar }

  // Tasks
  /// Each task's closing events in order, for reopens to cancel the latest: true when it was
  /// a counted completion.
  var closings: [UUID: [(counted: Bool, occurrence: String?, at: Date)]] = [:]
  var completions = 0
  var toNext: [TaskItem.Status: [UUID: Date]] = [:]
  var toSomeday: [UUID: [Date]] = [:]
  // Rituals
  var ritualDone: [Ritual.Kind: [LocalDay: Date]] = [:]
  var ritualKinds = Set<Ritual.Kind>()
  var skipped = Set<Ritual.Kind>()
  var annualReviews: [Date] = []
  // Goals
  var checkInsByGoal: [UUID: [Date]] = [:]
  var checkInDays: [LocalDay: Date] = [:]
  var goalWeeks: [UUID: Set<LocalDay>] = [:]

  /// Records `count` for `badge` and any tier it reaches for the first time.
  mutating func reach(_ badge: String, _ count: Int, _ event: AchievementEvent) {
    guard let definition = AchievementCatalog.badge(badge) else { return }
    result.progress[badge] = count
    for (index, threshold) in definition.thresholds.enumerated() where count >= threshold {
      guard crossed.insert("\(badge)#\(index)").inserted else { continue }
      result.crossings.append(
        AchievementCrossing(
          badgeID: badge, tier: index + 1, threshold: threshold, at: event.at,
          utcOffset: event.utcOffset, evidence: event.evidence))
    }
  }

  mutating func once(_ badge: String, _ event: AchievementEvent) { reach(badge, 1, event) }

  /// Adds `key` to `badge`'s distinct set and records the new count.
  mutating func distinct(_ badge: String, _ key: String, _ event: AchievementEvent) {
    var set = sets[badge, default: []]
    guard set.insert(key).inserted else { return }
    sets[badge] = set
    reach(badge, set.count, event)
  }

  func week(_ day: LocalDay) -> LocalDay { calendar.period(.week, containing: day).start }

  mutating func apply(_ event: AchievementEvent) {
    switch event.kind {
    case .done(let occurrence, let timeKnown):
      guard let task = event.taskID else { return }
      var stack = closings[task, default: []]
      // The same occurrence closed again without a reopen is a retry, not another completion.
      let retry =
        stack.last.map { last in
          last.counted
            && (occurrence != nil && last.occurrence == occurrence
              || occurrence == nil && last.at == event.at)
        } ?? false
      let counted = timeKnown && !retry
      stack.append((counted, occurrence, event.at))
      closings[task] = stack
      guard counted else { return }
      completions += 1
      reach("getting-things-done", completions, event)
      if let moved = toNext[.waiting]?[task], moved < event.at { once("follow-through", event) }
      if let moved = toNext[.someday]?[task], moved < event.at { once("plot-twist", event) }

    case .dropped:
      if let task = event.taskID { closings[task, default: []].append((false, nil, event.at)) }

    case .merged(let keep):
      guard let task = event.taskID else { return }
      closings[task, default: []].append((false, nil, event.at))
      once("seeing-double", event)
      // A then B: the duplicate kept earlier was itself merged away into a third task.
      if task != keep, mergedIntoChain(task, before: event.at, notFrom: keep) {
        once("russian-dolls", event)
      }
      if let revived = toNext[.someday]?[keep], revived < event.at {
        once("rascals-keep-pile", event)
      }
      merges[task] = (keep, event.at)

    case .reopened:
      guard let task = event.taskID, let last = closings[task]?.popLast() else { return }
      if last.counted {
        completions -= 1
        result.progress["getting-things-done"] = completions
      }

    case .statusChanged(let from, let to):
      guard let task = event.taskID else { return }
      if to == .next && (from == .someday || from == .waiting) {
        if toNext[from]?[task] == nil { toNext[from, default: [:]][task] = event.at }
        distinct(from == .someday ? "second-wind" : "got-it", task.uuidString, event)
      }
      if from == .someday && to == .next {
        if let parked = toSomeday[task]?.first,
          parked.addingTimeInterval(AchievementEvaluator.year) <= event.at
        {
          once("time-capsule", event)
        }
        if let day = event.day, day.month == 10, (25...31).contains(day.day) {
          once("hexs-necromancy", event)
        }
      }
      if from == .next && to == .someday { toSomeday[task, default: []].append(event.at) }

    case .swapped:
      once("change-of-plan", event)
      if let day = event.day, let planned = ritualDone[.dailyPlanning]?[day], planned < event.at {
        once("kitsus-plan-b", event)
      }

    case .inboxCleared:
      if let day = event.day { distinct("inbox-zero", day.iso, event) }

    case .projectRecovered:
      once("back-in-orbit", event)

    case .projectStatus(let to):
      if to == .done, let project = event.projectID {
        distinct("ship-it", project.uuidString, event)
      }

    case .goalStatus(let to):
      guard let goal = event.goalID else { return }
      if to == .dropped { once("graceful-exit", event) }
      if to == .achieved { distinct("achieved", goal.uuidString, event) }

    case .goalCreated:
      once("north-star", event)
      if let day = event.day, day.month == 1, day.day <= 7 { once("kiras-small-print", event) }

    case .ritualSkipped(let kind):
      skipped.insert(kind)

    case .ritualDone(let kind):
      if skipped.contains(kind) { once("the-cat-came-back", event) }
      if ritualKinds.insert(kind).inserted { reach("full-house", ritualKinds.count / 4, event) }
      if kind == .annualReview { annualReviews.append(event.at) }
      guard let day = event.day else { return }
      let first = ritualDone[kind]?[day] == nil
      if first { ritualDone[kind, default: [:]][day] = event.at }
      if day.weekday == 6 && day.day == 13 { once("black-cat", event) }
      if day.month == 2 && day.day == 29 { once("leap-cat", event) }
      switch kind {
      case .dailyPlanning:
        distinct("first-light", day.iso, event)
      case .shutdown:
        distinct("lights-out", day.iso, event)
        if let planned = ritualDone[.dailyPlanning]?[day], planned < event.at {
          distinct("bookends", day.iso, event)
        }
        if let reviewed = ritualDone[.weeklyReview]?[day], reviewed < event.at {
          once("yorus-night-shift", event)
        }
        if day.month == 12, (18...24).contains(day.day) { once("noels-out-of-office", event) }
      case .weeklyReview:
        distinct("sunday-best", week(day).iso, event)
        if let checked = checkInDays[day], checked < event.at { once("closing-the-loop", event) }
      case .annualReview:
        distinct("year-in-review", calendar.period(.year, containing: day).start.iso, event)
      }

    case .checkIn(let hasNote):
      guard let goal = event.goalID else { return }
      let earlier = checkInsByGoal[goal, default: []]
      if hasNote { once("dear-future-me", event) }
      if let first = earlier.first, first.addingTimeInterval(AchievementEvaluator.year) <= event.at
      {
        once("kames-long-swim", event)
      }
      // Checked in on this goal before a completed Annual Review, and again after it.
      if let first = earlier.first,
        annualReviews.contains(where: { first < $0 && $0 < event.at })
      {
        once("passing-the-torch", event)
      }
      checkInsByGoal[goal] = earlier + [event.at]
      guard let day = event.day else { return }
      if checkInDays[day] == nil { checkInDays[day] = event.at }
      distinct("honest-paws", day.iso, event)
      var weeks = goalWeeks[goal, default: []]
      if weeks.insert(week(day)).inserted {
        goalWeeks[goal] = weeks
        // The earliest goal to reach each threshold earns it.
        reach("still-here", max(result.progress["still-here"] ?? 0, weeks.count), event)
      }
      if let clock = event.clock, clock.hour == 11, clock.minute == 11 {
        once("make-a-wish", event)
      }
      if hasNote, day.month == 2, (8...14).contains(day.day) {
        once("kokoros-secret-admirer", event)
      }
    }
  }

  var merges: [UUID: (into: UUID, at: Date)] = [:]

  /// Whether a third task was merged into `task` before `before`: for a merge of B into C, an A
  /// other than C that was earlier merged into B.
  func mergedIntoChain(_ task: UUID, before: Date, notFrom keep: UUID) -> Bool {
    merges.contains {
      $0.value.into == task && $0.value.at < before && $0.key != task && $0.key != keep
    }
  }
}
