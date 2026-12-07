import Foundation
import TaskPriorityApple

/// Where reminders and events come from, fixed at launch.
///
/// Debug builds (running from Xcode) use a fake data set and never read or write the real
/// Reminders and Calendar. Real data in a Debug build needs `TP_REAL_DATA=1` in the scheme's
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
    switch self {
    case .real: return EventKitBridge()
    case .fake:
      let file = dataDirectory.appendingPathComponent(DataSource.fakeFileName)
      do {
        return try FakeBridge(fileURL: file)
      } catch {
        fatalError("Cannot read the fake data in \(file.path): \(error)")
      }
    }
  }

  static let fakeFileName = "fake-data.json"
}

extension UserDefaults {
  /// The app's preferences (list roles, settings). On fake data they live in their own suite,
  /// `<bundle id>.fake`, so fake list IDs never reach a real-data run and the other way round.
  /// On real data this is `.standard`. Use it instead of `UserDefaults.standard`.
  // UserDefaults is thread-safe but not marked Sendable in this SDK.
  nonisolated(unsafe) static let app: UserDefaults = {
    switch DataSource.current {
    case .real: return .standard
    case .fake:
      let bundle = Bundle.main.bundleIdentifier ?? "dev.pvillega.taskpriority"
      return UserDefaults(suiteName: "\(bundle).fake") ?? .standard
    }
  }()
}
