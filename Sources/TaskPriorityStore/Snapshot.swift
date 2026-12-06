import Foundation

/// A JSON copy of every reminder field EventKit exposes, taken before the first sync and before
/// bulk operations (C25, Q5). Restoring recreates reminders, which get new identifiers, so
/// SQLite rows must be remapped by content afterwards (M0 spike 6).
public struct ReminderSnapshot: Codable, Hashable, Sendable {
  public struct List: Codable, Hashable, Sendable {
    public var identifier: String
    public var title: String
    public var reminders: [Reminder]

    public init(identifier: String, title: String, reminders: [Reminder]) {
      self.identifier = identifier
      self.title = title
      self.reminders = reminders
    }
  }

  public struct Reminder: Codable, Hashable, Sendable {
    public var identifier: String
    public var externalIdentifier: String?
    public var title: String
    public var notes: String?
    public var url: String?
    public var priority: Int
    public var isCompleted: Bool
    public var completionDate: Date?
    /// Date components as written by EventKit, such as `["year": 2026, "month": 12, "day": 7]`.
    public var startDateComponents: [String: Int]?
    public var dueDateComponents: [String: Int]?
    /// Absolute alarm dates and relative offsets in seconds.
    public var alarmDates: [Date]
    public var alarmOffsets: [Double]
    /// Each rule as iCalendar RRULE text.
    public var recurrenceRules: [String]
    public var creationDate: Date?
    public var lastModifiedDate: Date?

    public init(
      identifier: String, externalIdentifier: String? = nil, title: String, notes: String? = nil,
      url: String? = nil, priority: Int = 0, isCompleted: Bool = false,
      completionDate: Date? = nil, startDateComponents: [String: Int]? = nil,
      dueDateComponents: [String: Int]? = nil, alarmDates: [Date] = [],
      alarmOffsets: [Double] = [], recurrenceRules: [String] = [], creationDate: Date? = nil,
      lastModifiedDate: Date? = nil
    ) {
      self.identifier = identifier
      self.externalIdentifier = externalIdentifier
      self.title = title
      self.notes = notes
      self.url = url
      self.priority = priority
      self.isCompleted = isCompleted
      self.completionDate = completionDate
      self.startDateComponents = startDateComponents
      self.dueDateComponents = dueDateComponents
      self.alarmDates = alarmDates
      self.alarmOffsets = alarmOffsets
      self.recurrenceRules = recurrenceRules
      self.creationDate = creationDate
      self.lastModifiedDate = lastModifiedDate
    }
  }

  public var takenAt: Date
  /// Why it was taken, such as "first sync" or "onboarding apply".
  public var reason: String
  public var lists: [List]

  public init(takenAt: Date, reason: String, lists: [List]) {
    self.takenAt = takenAt
    self.reason = reason
    self.lists = lists
  }
}

/// Snapshot files in one directory, keeping the newest `keep`.
public struct SnapshotStore: Sendable {
  public var directory: URL
  public var keep: Int

  public init(directory: URL, keep: Int = 10) {
    self.directory = directory
    self.keep = keep
  }

  /// ISO 8601 with milliseconds, so EventKit timestamps survive a round trip.
  private static func dateFormatter() -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
    return formatter
  }

  private static func encoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .formatted(dateFormatter())
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return encoder
  }

  /// Writes the snapshot, prunes older files beyond `keep`, and returns its URL.
  @discardableResult
  public func write(_ snapshot: ReminderSnapshot) throws -> URL {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withYear, .withMonth, .withDay, .withTime, .withFractionalSeconds]
    let stamp = formatter.string(from: snapshot.takenAt).replacingOccurrences(of: ":", with: "")
    let url = directory.appendingPathComponent("reminders-\(stamp).json")
    try Self.encoder().encode(snapshot).write(to: url, options: .atomic)
    for old in try files().dropFirst(keep) { try FileManager.default.removeItem(at: old) }
    return url
  }

  /// Snapshot files, newest first.
  public func files() throws -> [URL] {
    guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
    return try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: nil
    )
    .filter { $0.lastPathComponent.hasPrefix("reminders-") && $0.pathExtension == "json" }
    .sorted { $0.lastPathComponent > $1.lastPathComponent }
  }

  public func read(_ url: URL) throws -> ReminderSnapshot {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .formatted(Self.dateFormatter())
    return try decoder.decode(ReminderSnapshot.self, from: Data(contentsOf: url))
  }
}
