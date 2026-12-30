import CryptoKit
import Foundation
import TaskPriorityApple

/// Where reminders and events come from, fixed at launch.
///
/// Debug builds use fake data by default. Only a confirmed import reads real data in fake mode.
/// Running on real data in a Debug build needs `TP_REAL_DATA=1` in the scheme's
/// environment. Release builds use the real data; `TP_FAKE_DATA=1` switches any build to fake.
enum DataSource {
  case real
  case fake

  static let current: DataSource = {
    let environment = ProcessInfo.processInfo.environment
    if environment["TP_FAKE_DATA"] == "1" { return .fake }
    #if DEBUG
      return environment["TP_REAL_DATA"] == "1" ? .real : .fake
    #else
      return .real
    #endif
  }()

  /// `TP_DATA_DIR`, else a folder in Application Support: `TaskPriority` for a Release build on
  /// real data, `TaskPriority-Fake` on fake data, `TaskPriority-Debug` for a Debug build on real data.
  var dataDirectory: URL {
    if let path = ProcessInfo.processInfo.environment["TP_DATA_DIR"] {
      return URL(fileURLWithPath: path)
    }
    let name: String
    switch self {
    case .fake: name = "TaskPriority-Fake"
    case .real:
      #if DEBUG
        name = "TaskPriority-Debug"
      #else
        name = "TaskPriority"
      #endif
    }
    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent(name)
  }

  func makeBridge(dataDirectory: URL) -> any RemindersBridge {
    // Calendar's own Travel Time is a private property, so only the personal build reads it.
    #if !APP_STORE
      TravelTime.install()
    #endif
    switch self {
    case .real: return EventKitBridge()
    case .fake:
      let file = dataDirectory.appendingPathComponent(DataSource.fakeFileName)
      do {
        return try FakeBridge(fileURL: file, clock: { AppClock.now })
      } catch {
        fatalError("Cannot read the fake data in \(file.path): \(error)")
      }
    }
  }

  static let fakeFileName = "fake-data.json"
}

/// The app's current time. Use `AppClock.now` instead of `Date()`.
///
/// On fake data, `TP_NOW` freezes it at an ISO 8601 time, such as `2026-12-09T10:00:00+01:00`,
/// so UI tests and screenshots show the same state at any hour, and the guide picks its lines
/// with `SeededRandom`. The fake data set is then built around that time too. Real data always
/// uses the wall clock.
enum AppClock {
  static let fixed: Date? = {
    guard DataSource.current == .fake,
      let text = ProcessInfo.processInfo.environment["TP_NOW"]
    else { return nil }
    guard let date = try? Date(text, strategy: .iso8601) else {
      fatalError("TP_NOW is not an ISO 8601 time with a time zone: \(text)")
    }
    return date
  }()

  /// How far a UI test has moved the frozen clock on, with `advanceNotification`.
  nonisolated(unsafe) private(set) static var advanced: TimeInterval = 0

  static var now: Date { fixed.map { $0.addingTimeInterval(advanced) } ?? Date() }

  /// While `TP_NOW` freezes the clock, a UI test moves it on by posting this distributed
  /// notification with a number of minutes as its object, such as "119", to reach a time limit
  /// within one launch. `AppModel` listens for it only then.
  static let advanceNotification = Notification.Name("dev.pvillega.taskpriority.advanceClock")

  static func advance(minutes: Int) {
    guard fixed != nil else { return }
    advanced += Double(minutes) * 60
  }

  /// A fixed-seed generator (SplitMix64) for random choices, such as the guide's lines, while
  /// the clock is frozen.
  struct SeededRandom: RandomNumberGenerator {
    var state: UInt64 = 0x9E37_79B9_7F4A_7C15

    mutating func next() -> UInt64 {
      state &+= 0x9E37_79B9_7F4A_7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
      z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
      return z ^ (z >> 31)
    }
  }
}

extension UserDefaults {
  /// The app's preferences (list roles, settings). On fake data they live in their own suite,
  /// `<bundle id>.fake`, so fake list IDs never reach a real-data run and the other way round.
  /// With `TP_DATA_DIR` the suite also names that folder, so each data folder, such as a UI test's,
  /// starts with its own preferences. On real data this is `.standard`. Use it instead of
  /// `UserDefaults.standard`.
  // UserDefaults is thread-safe but not marked Sendable in this SDK.
  nonisolated(unsafe) static let app: UserDefaults = {
    switch DataSource.current {
    case .real: return .standard
    case .fake: return UserDefaults(suiteName: appDomain) ?? .standard
    }
  }()

  /// The preferences domain behind `app`: the bundle id, or the fake-data suite.
  static let appDomain: String = {
    let bundle = Bundle.main.bundleIdentifier ?? "dev.pvillega.taskpriority"
    guard DataSource.current == .fake else { return bundle }
    var suite = "\(bundle).fake"
    if let path = ProcessInfo.processInfo.environment["TP_DATA_DIR"] {
      let digest = SHA256.hash(data: Data(path.utf8))
      suite += "." + digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }
    return suite
  }()
}
