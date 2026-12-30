import TaskPriorityCore
import TaskPriorityStore
import XCTest

@testable import TaskPriority

/// The Mac App Store build's "Import from an earlier version…": a staged copy replaces the data
/// at the next launch, and a folder without a database is refused before anything changes.
final class DataImportTests: XCTestCase {
  var root: URL!

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory
      .appendingPathComponent("DataImportTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: root)
  }

  func folder(_ name: String) throws -> URL {
    let url = root.appendingPathComponent(name)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  func database(in folder: URL) -> String {
    folder.appendingPathComponent(DataImport.databaseName).path
  }

  func testStagedCopyReplacesTheDataAndKeepsTheOriginal() throws {
    let earlier = try folder("earlier")
    let current = try folder("current")
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    // A block scope closes each Store before the files are copied or moved.
    do {
      let store = try Store(path: database(in: earlier))
      try store.save(
        AreaRecord(Area(name: "Imported", kind: .work, weeklyHours: 12), at: now), at: now)
      try store.save(
        AreaRecord(Area(name: "Also imported", kind: .personal, weeklyHours: 3), at: now), at: now)
    }
    do {
      let store = try Store(path: database(in: current))
      try store.save(
        AreaRecord(Area(name: "Replaced", kind: .freeTime, weeklyHours: 1), at: now), at: now)
    }
    let snapshots = try folder("earlier/\(DataImport.snapshotsName)")
    try Data("snapshot".utf8).write(to: snapshots.appendingPathComponent("one.json"))

    try DataImport.stage(from: earlier, into: current, includeFakeData: false)
    // Staging changes nothing until the next launch applies it.
    XCTAssertEqual(try Store(path: database(in: current)).areas().map(\.name), ["Replaced"])

    DataImport.applyStaged(in: current)

    XCTAssertEqual(
      try Store(path: database(in: current)).areas().map(\.name), ["Also imported", "Imported"])
    XCTAssertEqual(
      try String(
        contentsOf: current.appendingPathComponent("\(DataImport.snapshotsName)/one.json"),
        encoding: .utf8),
      "snapshot")
    XCTAssertFalse(
      FileManager.default.fileExists(
        atPath: current.appendingPathComponent(DataImport.stagingName).path))
    XCTAssertEqual(
      try Store(path: database(in: earlier)).areas().map(\.name), ["Also imported", "Imported"])
  }

  func testFolderWithoutDatabaseIsRefused() throws {
    let empty = try folder("empty")
    let current = try folder("current")
    XCTAssertThrowsError(try DataImport.stage(from: empty, into: current, includeFakeData: false)) {
      XCTAssertEqual(
        ($0 as? DataImport.Failure)?.description, DataImport.Failure.noDatabase.description)
    }
    XCTAssertFalse(
      FileManager.default.fileExists(
        atPath: current.appendingPathComponent(DataImport.stagingName).path))
  }
}
