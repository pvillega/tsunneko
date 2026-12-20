import Foundation
import TaskPriorityCore

/// One call from `tp-mcp` to the app: the Q20 tools, and nothing bulk or destructive.
public enum IPCRequest: Codable, Sendable, Equatable {
  /// One inbox item per line, parsed with the capture grammar (D5).
  case capture(text: String)
  case now
  case today
  case complete(id: UUID, feedback: EstimateFeedback? = nil)
  case snooze(SnoozeRequest)
  case status(id: UUID, status: TaskItem.Status)
  case list(ListRequest)
  case clarify(ClarifyRequest)
  /// Read-only: goals with their horizon, serving projects and latest check-in.
  case goals
  /// Read-only: the Stats page's numbers for one week, month or Annual Review year.
  case stats(StatsRequest)
}

public struct StatsRequest: Codable, Sendable, Equatable {
  /// week, month or year (the Annual Review year).
  public var period: StatPeriodKind
  /// 0 for the current period, -1 for the one before, and so on.
  public var offset: Int?

  public init(period: StatPeriodKind, offset: Int? = nil) {
    self.period = period
    self.offset = offset
  }
}

/// One period's stats and their comparison, as on the Stats page. No task titles.
public struct StatsSummary: Codable, Sendable, Equatable {
  public struct Metric: Codable, Sendable, Equatable {
    public var id: String
    public var unit: String
    /// nil means no data, which is not 0.
    public var value: Double?
    /// The same point in the previous period; nil when that window has no full data.
    public var previous: Double?

    /// Writes no data as an explicit null, as the MCP tool description promises.
    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(id, forKey: .id)
      try container.encode(unit, forKey: .unit)
      try container.encode(value, forKey: .value)
      try container.encode(previous, forKey: .previous)
    }
  }

  public var period: StatPeriodKind
  public var start: String
  /// Inclusive.
  public var end: String
  public var countedThrough: String
  public var comparedWith: String
  public var finished: Bool
  public var dataStart: String?
  public var metrics: [Metric]
  public struct Group: Codable, Sendable, Equatable {
    public var kind: StatGroupKind
    public var id: UUID
    public var name: String?
    public var metrics: [Metric]
  }
  /// Older app versions return only totals.
  public var groups: [Group]?
  public var goalCheckIns: [GoalCheckInDay]
}

extension StatsSummary {
  public init(from decoder: any Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    period = try fields.decode(StatPeriodKind.self, forKey: .period)
    start = try fields.decode(String.self, forKey: .start)
    end = try fields.decode(String.self, forKey: .end)
    countedThrough = try fields.decode(String.self, forKey: .countedThrough)
    comparedWith = try fields.decode(String.self, forKey: .comparedWith)
    finished = try fields.decode(Bool.self, forKey: .finished)
    dataStart = try fields.decodeIfPresent(String.self, forKey: .dataStart)
    metrics = try fields.decode([Metric].self, forKey: .metrics)
    groups = try fields.decodeIfPresent([Group].self, forKey: .groups)
    goalCheckIns = try fields.decodeIfPresent([GoalCheckInDay].self, forKey: .goalCheckIns) ?? []
  }
}

public struct SnoozeRequest: Codable, Sendable, Equatable {
  public var id: UUID
  /// A `SnoozePreset` raw value, such as "tomorrow". Ignored when `until` is set.
  public var preset: String?
  public var until: Date?
  public var resumeNote: String?

  public init(id: UUID, preset: String? = nil, until: Date? = nil, resumeNote: String? = nil) {
    self.id = id
    self.preset = preset
    self.until = until
    self.resumeNote = resumeNote
  }
}

public struct ListRequest: Codable, Sendable, Equatable {
  /// nil means inbox and next actions.
  public var statuses: [TaskItem.Status]?
  /// A project name or id.
  public var project: String?

  public init(statuses: [TaskItem.Status]? = nil, project: String? = nil) {
    self.statuses = statuses
    self.project = project
  }
}

public struct Estimate: Codable, Sendable, Equatable {
  public var min: Int
  public var likely: Int
  public var max: Int

  public init(min: Int, likely: Int, max: Int) {
    self.min = min
    self.likely = likely
    self.max = max
  }
}

/// Clarifies one inbox item (flow 2). Fields left out keep what capture parsed.
public struct ClarifyRequest: Codable, Sendable, Equatable {
  public enum Outcome: String, Codable, Sendable, CaseIterable {
    case next, waiting, someday, done, drop
  }

  public var id: UUID
  public var title: String?
  public var outcome: Outcome
  /// A project name or id.
  public var project: String?
  /// An area name or id.
  public var area: String?
  /// Who it waits on; needed for the waiting outcome.
  public var waitingFor: String?
  public var followUp: Date?
  public var deferUntil: Date?
  public var deadline: Date?
  public var time: Date?
  public var timedKind: TaskItem.TimedKind?
  public var estimate: Estimate?

  public init(
    id: UUID, title: String? = nil, outcome: Outcome, project: String? = nil,
    area: String? = nil, waitingFor: String? = nil, followUp: Date? = nil,
    deferUntil: Date? = nil, deadline: Date? = nil, time: Date? = nil,
    timedKind: TaskItem.TimedKind? = nil, estimate: Estimate? = nil
  ) {
    self.id = id
    self.title = title
    self.outcome = outcome
    self.project = project
    self.area = area
    self.waitingFor = waitingFor
    self.followUp = followUp
    self.deferUntil = deferUntil
    self.deadline = deadline
    self.time = time
    self.timedKind = timedKind
    self.estimate = estimate
  }
}

/// The app's answer. `tp-mcp` shows the payload to the model as JSON.
public enum IPCResponse: Codable, Sendable, Equatable {
  case tasks([TaskSummary])
  case task(TaskSummary)
  case list(ListResult)
  case now(NowResult)
  case today(TodayResult)
  case goals([GoalSummary])
  case stats(StatsSummary)
  case failure(String)
}

/// A goal as the model sees it. Goals rank nothing in `now`; they explain why projects matter.
public struct GoalSummary: Codable, Sendable, Equatable {
  public struct CheckIn: Codable, Sendable, Equatable {
    public var rating: GoalCheckIn.Rating
    public var note: String
    public var at: Date
  }

  public var id: UUID
  public var name: String
  public var doneWhen: String
  public var why: String
  public var obstacle: String
  public var area: String?
  public var horizon: Goal.Horizon
  public var targetYear: Int?
  public var status: Goal.Status
  /// Projects that serve this goal.
  public var projects: [ProjectSummary]
  /// Minutes logged this week on those projects.
  public var minutesThisWeek: Int
  public var latestCheckIn: CheckIn?
}

/// A task as the model sees it, with project and area names instead of ids.
public struct TaskSummary: Codable, Sendable, Equatable {
  public var id: UUID
  public var title: String
  public var status: TaskItem.Status
  public var project: String?
  public var area: String?
  public var deferUntil: Date?
  public var snoozedUntil: Date?
  public var time: Date?
  public var timedKind: TaskItem.TimedKind?
  public var deadline: Date?
  public var estimate: Estimate?
  public var waitingFor: String?
  public var followUp: Date?
  public var resumeNote: String?
  /// Whether the task has its reminder yet; inbox items live in SQLite only (Q2).
  public var inReminders: Bool
}

public struct ProjectSummary: Codable, Sendable, Equatable {
  public var name: String
  public var area: String?
  public var status: Project.Status
}

public struct ListResult: Codable, Sendable, Equatable {
  public var tasks: [TaskSummary]
  /// Names usable in `clarify`.
  public var projects: [ProjectSummary]
  public var areas: [String]
}

public struct CommitmentSummary: Codable, Sendable, Equatable {
  public var title: String
  public var start: Date
  public var end: Date?
  public var travelMinutes: Int?
  /// Set for an appointment reminder (R4-Q1).
  public var taskID: UUID?
}

public struct NowResult: Codable, Sendable, Equatable {
  public enum Kind: String, Codable, Sendable { case task, commitment, nothing }

  public var kind: Kind
  public var task: TaskSummary?
  public var why: String?
  public var commitment: CommitmentSummary?
  public var allDay: [String]
  /// Starving projects the pick did not serve (Q11).
  public var waiting: [String]
  public var missed: [TaskSummary]
}

public struct TodayResult: Codable, Sendable, Equatable {
  public struct Group: Codable, Sendable, Equatable {
    /// nil for an area's single actions.
    public var project: String?
    public var area: String
    public var starving: Bool
    public var tasks: [TaskSummary]
  }

  public var commitments: [CommitmentSummary]
  public var allDay: [String]
  public var groups: [Group]
}

/// JSON with local-time ISO 8601 dates, used on the socket and for the model.
public enum IPCCoding {
  public static func encoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    encoder.dateEncodingStrategy = .custom { date, encoder in
      var container = encoder.singleValueContainer()
      try container.encode(format(date))
    }
    return encoder
  }

  public static func decoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .custom { decoder in
      let container = try decoder.singleValueContainer()
      let text = try container.decode(String.self)
      guard let date = parseDate(text) else {
        throw DecodingError.dataCorruptedError(
          in: container, debugDescription: "Not an ISO 8601 date: \(text)")
      }
      return date
    }
    return decoder
  }

  public static func format(_ date: Date) -> String {
    formatter("yyyy-MM-dd'T'HH:mm:ssXXXXX").string(from: date)
  }

  /// ISO 8601 with or without seconds, fraction or offset; no offset means local time.
  /// A date alone means the start of that day.
  public static func parseDate(_ text: String) -> Date? {
    let formats = [
      "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX", "yyyy-MM-dd'T'HH:mmXXXXX",
      "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm", "yyyy-MM-dd",
    ]
    let text = text.trimmingCharacters(in: .whitespaces)
    for format in formats {
      if let date = formatter(format).date(from: text) { return date }
    }
    return nil
  }

  private static func formatter(_ format: String) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .current
    formatter.dateFormat = format
    return formatter
  }
}
