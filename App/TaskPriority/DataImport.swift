import AppKit
import Foundation
import TaskPriorityStore

/// Copies an earlier version's data into this one. The Mac App Store build is sandboxed, so it
/// keeps its data in its container and cannot open the personal build's folder in
/// ~/Library/Application Support by itself: the owner picks that folder in an open panel, which
/// grants read-only access to it. The original stays in place, so the earlier version keeps
/// working. Reminders and Calendar hold the tasks themselves and are not touched.
///
/// The copy is staged first and validated by opening it as a `Store`, which migrates it and
/// refuses one a newer build wrote. It replaces the data at the next launch, before anything
/// opens the database or reads the preferences (`AppEntry`).
enum DataImport {
  static let databaseName = "task-priority.sqlite"
  static let snapshotsName = "snapshots"
  /// The app's preferences (settings, list roles), which the personal build copies into its data
  /// folder because a sandboxed app can't read another app's preferences file.
  static let preferencesName = "preferences.plist"
  static let stagingName = "import"

  enum Failure: Error, CustomStringConvertible {
    case noDatabase
    case newerDatabase

    var description: String {
      switch self {
      case .noDatabase:
        "That folder has no Tsunneko data. Choose the folder that holds task-priority.sqlite."
      case .newerDatabase:
        "That data comes from a newer version of Tsunneko. Update this one first."
      }
    }
  }

  /// The earlier version's data folder, outside the sandbox container.
  static var earlierFolder: URL {
    let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
    return URL(fileURLWithPath: home)
      .appendingPathComponent("Library/Application Support/TaskPriority")
  }

  /// Copies the database, snapshots and preferences from `source` into a staging folder inside
  /// `dataDirectory`, and the fake data set too when `includeFakeData` is set.
  static func stage(from source: URL, into dataDirectory: URL, includeFakeData: Bool) throws {
    let files = FileManager.default
    guard files.fileExists(atPath: source.appendingPathComponent(databaseName).path) else {
      throw Failure.noDatabase
    }
    let staging = dataDirectory.appendingPathComponent(stagingName)
    try? files.removeItem(at: staging)
    try files.createDirectory(at: staging, withIntermediateDirectories: true)
    do {
      // The write-ahead log holds changes not yet in the database file; SQLite rebuilds the
      // shared-memory index from it.
      var names = [databaseName, databaseName + "-wal", snapshotsName, preferencesName]
      if includeFakeData { names.append(DataSource.fakeFileName) }
      for name in names where files.fileExists(atPath: source.appendingPathComponent(name).path) {
        try files.copyItem(
          at: source.appendingPathComponent(name), to: staging.appendingPathComponent(name))
      }
      do {
        _ = try Store(path: staging.appendingPathComponent(databaseName).path)
      } catch StoreError.newerDatabase {
        throw Failure.newerDatabase
      }
    } catch {
      try? files.removeItem(at: staging)
      throw error
    }
  }

  /// Moves a staged copy into place, replacing the current data. Call it before anything opens
  /// the database or reads the preferences.
  static func applyStaged(in dataDirectory: URL) {
    let files = FileManager.default
    let staging = dataDirectory.appendingPathComponent(stagingName)
    guard files.fileExists(atPath: staging.appendingPathComponent(databaseName).path) else {
      return
    }
    // `relaunch` starts this instance before the one that staged the copy has quit. Wait for it,
    // so it can't write to the old files or remove the MCP socket after this one opens it.
    let own = ProcessInfo.processInfo.processIdentifier
    let others = NSRunningApplication.runningApplications(
      withBundleIdentifier: Bundle.main.bundleIdentifier ?? ""
    )
    .filter { $0.processIdentifier != own && $0.bundleURL == Bundle.main.bundleURL }
    .map(\.processIdentifier)
    for _ in 0..<100 where others.contains(where: { kill($0, 0) == 0 }) {
      Thread.sleep(forTimeInterval: 0.1)
    }
    for name in [
      databaseName, databaseName + "-wal", databaseName + "-shm", snapshotsName,
      DataSource.fakeFileName,
    ] {
      let staged = staging.appendingPathComponent(name)
      let current = dataDirectory.appendingPathComponent(name)
      // A staged database replaces all three files; the others only when they were copied.
      guard name.hasPrefix(databaseName) || files.fileExists(atPath: staged.path) else {
        continue
      }
      try? files.removeItem(at: current)
      try? files.moveItem(at: staged, to: current)
    }
    if let data = try? Data(contentsOf: staging.appendingPathComponent(preferencesName)),
      let preferences = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any]
    {
      UserDefaults.app.setPersistentDomain(preferences, forName: UserDefaults.appDomain)
    }
    try? files.removeItem(at: staging)
  }

  /// Writes the app's preferences into its data folder, so a sandboxed build can import them.
  static func exportPreferences(to dataDirectory: URL) {
    guard let preferences = UserDefaults.app.persistentDomain(forName: UserDefaults.appDomain),
      let data = try? PropertyListSerialization.data(
        fromPropertyList: preferences, format: .binary, options: 0)
    else { return }
    try? data.write(to: dataDirectory.appendingPathComponent(preferencesName), options: .atomic)
  }

  /// Whether another copy of Tsunneko is running. It may write while the copy is taken.
  static var otherCopyRunning: Bool {
    let own = ProcessInfo.processInfo.processIdentifier
    return NSWorkspace.shared.runningApplications.contains {
      $0.processIdentifier != own && $0.localizedName == "Tsunneko"
    }
  }

  /// The `TP_*` launch settings `relaunch` hands to the new instance, in Application Support
  /// (the container, in the sandboxed build), which doesn't depend on those settings.
  static var launchSettingsFile: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Tsunneko-relaunch.plist")
  }

  /// Opens a new instance of the app, which waits for this one to quit and then applies the
  /// staged copy. It doesn't wait for the launch to finish, since the new instance waits for this
  /// one; if the launch fails, the copy applies the next time the owner opens the app.
  ///
  /// macOS drops the environment a sandboxed app passes to an app it opens, so the `TP_*`
  /// settings, such as `TP_FAKE_DATA` and `TP_DATA_DIR`, go in `launchSettingsFile` instead, and
  /// `restoreLaunchSettings` puts them back so the new instance opens the same data folder.
  @MainActor static func relaunch() {
    let settings = ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("TP_") }
    if !settings.isEmpty {
      try? FileManager.default.createDirectory(
        at: launchSettingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
      (settings as NSDictionary).write(to: launchSettingsFile, atomically: true)
    }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    NSWorkspace.shared.openApplication(
      at: Bundle.main.bundleURL, configuration: configuration, completionHandler: nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
  }

  /// Sets the `TP_*` settings `relaunch` saved, if they are less than a minute old, and removes the
  /// file. Call it at launch, before anything reads the environment.
  static func restoreLaunchSettings() {
    let file = launchSettingsFile
    defer { try? FileManager.default.removeItem(at: file) }
    guard
      let saved = try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]
        as? Date,
      Date().timeIntervalSince(saved) < 60,
      let settings = NSDictionary(contentsOf: file) as? [String: String]
    else { return }
    for (key, value) in settings where key.hasPrefix("TP_") { setenv(key, value, 1) }
  }
}
