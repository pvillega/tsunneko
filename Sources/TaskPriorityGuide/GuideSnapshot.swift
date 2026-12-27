import Foundation
import TaskPriorityCore

/// What the guide can talk about. Unprompted remarks win in the order `Rules.unprompted` lists
/// them; the cases after `endOfDay` that react to an action speak right after it.
public enum GuideTrigger: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
  case overdue, headsUp, ritualDue, overLimit, inboxGrowing, projectStarving, taskCompleted
  case freeGap, idle, endOfDay
  // Reactions to an action (a `GuideEvent`), then three more unprompted remarks (welcomeBack,
  // weekRecap, streaksSafe).
  case statsMilestone, achievementUnlocked, ritualFinished, goalClosed, goalCheckedIn
  case inboxCleared, projectSwapped, taskDropped, welcomeBack, weekRecap, streaksSafe

  /// The placeholders the engine can fill for this trigger. A pack line may use only these.
  public var placeholders: Set<String> {
    switch self {
    case .overdue: ["task", "when", "appointment", "day"]
    case .headsUp: ["event", "minutes", "travel", "task", "waiting", "person"]
    case .ritualDue: ["done"]
    case .overLimit: ["projects", "kind", "limit", "goals", "area", "percent", "tasks"]
    case .inboxGrowing: ["count", "days"]
    case .projectStarving: ["project", "days", "share", "other"]
    case .taskCompleted: ["done", "weekday", "minutes"]
    case .freeGap: ["minutes", "event", "task"]
    case .idle: ["hours", "task"]
    case .endOfDay: ["done", "time"]
    case .statsMilestone: ["count", "days"]
    case .achievementUnlocked: ["achievement", "count"]
    case .ritualFinished: ["done"]
    case .goalClosed, .goalCheckedIn: ["goal"]
    case .inboxCleared: ["count"]
    case .projectSwapped: ["project"]
    case .taskDropped: ["task", "days"]
    case .welcomeBack: ["days", "task"]
    case .weekRecap: ["done", "before"]
    case .streaksSafe: []
    }
  }

  /// The tags the engine can set for this trigger. A line with `when` tags shows only when the
  /// situation has all of them. Some name which case of the trigger happened, such as `missed`.
  public var tags: Set<String> {
    switch self {
    case .overdue: ["deadline", "missed"]
    case .headsUp: ["commitment", "cue", "followUp"]
    case .ritualDue: Set(Ritual.Kind.allCases.map(\.rawValue))
    case .overLimit: ["goals", "projects", "plan", "hours"]
    case .taskCompleted: ["milestone", "firstOfDay", "clear"]
    case .freeGap: ["short", "long"]
    case .idle: ["idle", "snoozed"]
    case .endOfDay: ["nothingDone", "goodDay"]
    case .statsMilestone: ["total", "streak", "weekRecord", "dayRecord"]
    case .ritualFinished: Set(Ritual.Kind.allCases.map(\.rawValue)).union(["finished", "skipped"])
    case .goalClosed: ["achieved", "dropped"]
    case .goalCheckedIn: Set(GoalCheckIn.Rating.allCases.map(\.rawValue))
    case .welcomeBack: ["long", "backlog"]
    case .weekRecap: ["record", "better", "quiet"]
    case .achievementUnlocked: ["several", "adoration"]
    case .inboxGrowing, .projectStarving, .inboxCleared, .projectSwapped, .taskDropped,
      .streaksSafe:
      []
    }
  }
}

/// The expressions every mascot's art provides (Mascot look: the shared expression set).
public enum GuideMood: String, CaseIterable, Codable, Sendable {
  case smug, pleased, annoyed, worried, sleepy, proud
}

/// How much the guide talks, chosen in Settings.
public enum GuideChattiness: String, CaseIterable, Codable, Sendable {
  /// Only reacts to completed tasks.
  case quiet
  /// One bubble each time the menu opens, at most 6 an hour and 15 a day.
  case normal
  /// Same rules with twice the hourly and daily caps.
  case chatty

  var hourlyCap: Int { self == .chatty ? 12 : 6 }
  var dailyCap: Int { self == .chatty ? 30 : 15 }
}

public struct GuideSettings: Codable, Equatable, Sendable {
  public var chattiness = GuideChattiness.normal
  /// The inbox counts as growing at this many items…
  public var inboxItems = 10
  /// …or when its oldest item is older than this many days.
  public var inboxDays = 3

  public init() {}

  /// Missing keys keep their defaults, so settings saved by an older build still load.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    chattiness = try container.decodeIfPresent(GuideChattiness.self, forKey: .chattiness) ?? .normal
    inboxItems = try container.decodeIfPresent(Int.self, forKey: .inboxItems) ?? 10
    inboxDays = try container.decodeIfPresent(Int.self, forKey: .inboxDays) ?? 3
  }
}

/// A task as the guide names it: an id that stays the same across snapshots, and its title.
public struct GuideTask: Hashable, Sendable {
  public var id: String
  public var title: String

  public init(id: String, title: String) {
    self.id = id
    self.title = title
  }
}

/// The app's state when the menu opens or after an action. The app fills it from what it already
/// computes (Now view, day strip, limit warnings, due rituals, history); the engine only reads it.
public struct GuideSnapshot: Sendable {
  public struct Deadline: Hashable, Sendable {
    public var task: GuideTask
    public var due: Date
    public init(task: GuideTask, due: Date) {
      self.task = task
      self.due = due
    }
  }

  /// A commitment that will take over Now. `id` must differ per occurrence.
  public struct Commitment: Hashable, Sendable {
    public var id: String
    public var title: String
    /// When it takes over Now: start minus travel.
    public var takeover: Date
    public var travelMinutes: Int?
    public init(id: String, title: String, takeover: Date, travelMinutes: Int? = nil) {
      self.id = id
      self.title = title
      self.takeover = takeover
      self.travelMinutes = travelMinutes
    }
  }

  /// A cue reminder whose time came, or a Waiting For item whose follow-up date came.
  public struct Due: Hashable, Sendable {
    public var task: GuideTask
    public var at: Date
    /// Who the owner is waiting for; only for follow-ups.
    public var person: String?
    public init(task: GuideTask, at: Date, person: String? = nil) {
      self.task = task
      self.at = at
      self.person = person
    }
  }

  public struct DueRitual: Hashable, Sendable {
    public var kind: Ritual.Kind
    public var trigger: Date
    public var expiryHours: Double
    public init(kind: Ritual.Kind, trigger: Date, expiryHours: Double) {
      self.kind = kind
      self.trigger = trigger
      self.expiryHours = expiryHours
    }
  }

  public struct Starving: Hashable, Sendable {
    public var projectID: UUID
    public var name: String
    public var isWork: Bool
    /// Working days unseen, or nil when the project is starving because it is behind its share.
    public var unseenDays: Int?
    public var share: Double
    public init(projectID: UUID, name: String, isWork: Bool, unseenDays: Int?, share: Double) {
      self.projectID = projectID
      self.name = name
      self.isWork = isWork
      self.unseenDays = unseenDays
      self.share = share
    }
  }

  public struct Pick: Hashable, Sendable {
    public var task: GuideTask
    public var likelyMinutes: Int?
    public var projectName: String?
    public var isFreeTime: Bool
    public init(
      task: GuideTask, likelyMinutes: Int? = nil, projectName: String? = nil,
      isFreeTime: Bool = false
    ) {
      self.task = task
      self.likelyMinutes = likelyMinutes
      self.projectName = projectName
      self.isFreeTime = isFreeTime
    }
  }

  /// Screens that already deal with a trigger, so the guide doesn't repeat them.
  public enum Screen: Hashable, Sendable {
    case inbox
    case ritual(Ritual.Kind)
  }

  /// When the menu opened. The guide says at most one unprompted thing per opening.
  public var menuOpenedAt: Date
  public var isWorkTime = false
  /// Today's work hours, from the first start to the last end; nil on a day off.
  public var workHoursToday: DateInterval?
  /// A calendar event or appointment has taken over Now.
  public var commitmentInProgress = false
  public var openScreen: Screen?

  public var deadlinesPassed: [Deadline] = []
  /// Appointments from earlier days that were not done (Now view's Missed list).
  public var missedAppointments: [Deadline] = []
  public var nextCommitment: Commitment?
  /// Minutes until the next takeover today, or nil when nothing else takes over today.
  public var minutesUntilTakeover: Int?
  public var cuesDue: [Due] = []
  public var followUpsDue: [Due] = []
  public var dueRituals: [DueRitual] = []
  public var limitWarnings: [LimitWarning] = []
  /// Planned hours against capacity, for the amber level (above 85%) below the limit.
  public var capacityLoad: Double?
  public var areaNames: [UUID: String] = [:]
  public var inboxCount = 0
  public var oldestInboxItem: Date?
  /// Starving projects the pick did not serve, most starving first (Now view's waiting line).
  public var starving: [Starving] = []
  public var pick: Pick?
  public var doneToday = 0
  public var doneThisWeek = 0
  /// The latest Done or worked mark, or wake from sleep, whichever is later.
  public var lastActivity: Date?
  /// A task snoozed three or more times.
  public var repeatedlySnoozed: GuideTask?
  /// Nothing is left for Now to pick, so the plan is clear.
  public var nowIsEmpty = false
  /// Days since the menu was last opened on an earlier day.
  public var daysAway: Int?
  /// Today is the last work day before days off, and a streak that they pause has a run going.
  /// Set by `applyStreaksPause`.
  public var streaksPauseNext = false
  public var stats = GuideStats()

  public init(menuOpenedAt: Date) {
    self.menuOpenedAt = menuOpenedAt
  }
}

extension GuideSnapshot {
  /// Today's work hours and whether it is work time now, from the engine's view of the day.
  /// A day that is not a work day, a full holiday or calendar time off has no work hours, so the
  /// guide's work-hours remarks (week recap, idle, end of day) stay quiet on it.
  /// `workDays` are `Calendar` weekdays (1 = Sunday); minutes count from midnight.
  public mutating func applyWorkHours(
    _ context: EngineContext, workDays: Set<Int>, startMinute: Int, endMinute: Int
  ) {
    let now = context.now
    let calendar = context.calendar
    isWorkTime = context.isWorkTime
    workHoursToday = nil
    guard workDays.contains(calendar.component(.weekday, from: now)),
      !context.isFullHoliday(now)
    else { return }
    let day = calendar.startOfDay(for: now)
    workHoursToday = DateInterval(
      start: calendar.date(atMinute: startMinute, of: day)!,
      end: calendar.date(atMinute: max(endMinute, startMinute), of: day)!)
  }

  /// Sets `streaksPauseNext` when today is a work day, tomorrow is a day off (not a work day, a
  /// full holiday or calendar time off, as Stats counts them) and a Daily planning, Shutdown or
  /// A task done streak has a run going. Days off pause those streaks. They don't pause the
  /// Weekly Review's, so it doesn't count. Rituals missing from `rituals` were turned off in
  /// Settings, so their streaks don't count either.
  public mutating func applyStreaksPause(
    _ context: EngineContext, workDays: Set<Int>, streaks: [Streak], rituals: Set<Ritual.Kind>
  ) {
    let calendar = context.calendar
    let today = calendar.startOfDay(for: context.now)
    let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
    let isWorkDay = { (day: Date) in
      workDays.contains(calendar.component(.weekday, from: day)) && !context.isFullHoliday(day)
    }
    streaksPauseNext =
      isWorkDay(today) && !isWorkDay(tomorrow)
      && streaks.contains { streak in
        guard streak.kind != .weeklyReview, streak.current > 0 else { return false }
        return Ritual.Kind(rawValue: streak.kind.rawValue).map(rituals.contains) ?? true
      }
  }
}

/// What the owner has done so far, counted from the history of Done marks. The app fills it with
/// `init(doneAt:workDays:now:calendar:)`.
public struct GuideStats: Equatable, Sendable {
  public var doneTotal = 0
  /// Work days in a row, up to today, with at least one Done. Days off neither add to it nor
  /// break it, and a today with nothing done yet doesn't break it.
  public var streakDays = 0
  /// The most Done on any earlier day.
  public var bestDayBefore = 0
  /// The most Done in any week before this one.
  public var bestWeekBefore = 0
  public var doneLastWeek = 0
  public var doneWeekBeforeLast = 0
  /// The most Done in any week before last week.
  public var bestWeekBeforeLast = 0

  public init() {}

  /// `workDays` are `Calendar` weekdays (1 = Sunday). `daysOff` are full days off (holidays and
  /// calendar time off), as the start of each day: like non-work days, they pause the streak.
  public init(
    doneAt dates: [Date], workDays: Set<Int>, daysOff: Set<Date> = [], now: Date,
    calendar: Calendar
  ) {
    doneTotal = dates.count
    let today = calendar.startOfDay(for: now)
    let perDay = Dictionary(grouping: dates) { calendar.startOfDay(for: $0) }.mapValues(\.count)
    bestDayBefore = perDay.filter { $0.key < today }.values.max() ?? 0
    let first = perDay.keys.min() ?? today
    var day = today
    while day >= first {
      if workDays.contains(calendar.component(.weekday, from: day)) && !daysOff.contains(day) {
        if perDay[day] != nil {
          streakDays += 1
        } else if day < today {
          break
        }
      }
      // Back to midnight each step: where DST starts at midnight, a day can start at 01:00.
      day =
        calendar.date(byAdding: .day, value: -1, to: day).map(calendar.startOfDay) ?? .distantPast
    }
    let perWeek = Dictionary(grouping: dates) {
      calendar.dateInterval(of: .weekOfYear, for: $0)?.start ?? $0
    }.mapValues(\.count)
    let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? today
    let lastWeek = calendar.date(byAdding: .weekOfYear, value: -1, to: thisWeek) ?? thisWeek
    let weekBefore = calendar.date(byAdding: .weekOfYear, value: -2, to: thisWeek) ?? lastWeek
    bestWeekBefore = perWeek.filter { $0.key < thisWeek }.values.max() ?? 0
    bestWeekBeforeLast = perWeek.filter { $0.key < lastWeek }.values.max() ?? 0
    doneLastWeek = perWeek[lastWeek] ?? 0
    doneWeekBeforeLast = perWeek[weekBefore] ?? 0
  }
}

/// Something the owner just did in the menu.
public enum GuideEvent: Sendable {
  /// A task marked Done. `minutesWorked` is set only when the app knows it.
  case completed(
    GuideTask, createdAt: Date, estimate: EstimateRange? = nil, minutesWorked: Int? = nil)
  /// An achievement unlocked, once per `id`. It joins the memory's queue of unlocks, which
  /// speaks even when the unlock came while the menu was closed.
  case achievementUnlocked(id: String, name: String, adoration: Bool = false)
  /// A ritual's window was finished, or skipped.
  case ritualFinished(Ritual.Kind, skipped: Bool)
  /// A goal was marked achieved or dropped.
  case goalClosed(id: String, name: String, achieved: Bool)
  case goalCheckedIn(name: String, rating: GoalCheckIn.Rating)
  /// An inbox item was clarified; the snapshot says how many are left.
  case clarified
  /// "Swap to this project" on a project behind its share.
  case swapped(projectID: String, name: String)
  case dropped(GuideTask, createdAt: Date)
}

/// An unlocked achievement waiting for the guide to remark on it.
public struct GuideAchievement: Codable, Hashable, Sendable {
  public var id: String
  /// The title as the app shows it.
  public var name: String
  /// A rare achievement that gets its own heartfelt line instead of praise. Adoration is never
  /// merged into a burst, and waits up to 60 days instead of 7.
  public var adoration: Bool

  public init(id: String, name: String, adoration: Bool = false) {
    self.id = id
    self.name = name
    self.adoration = adoration
  }
}

/// What the guide says.
public struct GuideBubble: Hashable, Sendable {
  public var trigger: GuideTrigger
  public var lineID: String
  public var text: String
  public var mood: GuideMood
  /// The owner's action this bubble answers, as passed to `GuideEngine.decide`.
  public var action: String?
  /// For an `achievementUnlocked` bubble, the `GuideAchievement` id its line names: the
  /// adoration, or the first of a burst.
  public var achievement: String? = nil
  /// Whether the line is an adoration line, which the app keeps on screen longer.
  public var adoration = false
}
