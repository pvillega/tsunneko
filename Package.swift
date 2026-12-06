// swift-tools-version: 6.0
import PackageDescription

// Platform-independent core logic (models, prioritization, scheduling rules) and
// the SQLite store. Keep Apple-only frameworks (EventKit, SwiftUI, AppKit, UIKit)
// out of this package so `swift test` runs on Linux orbs as well as on macOS.
// On Linux, GRDB needs the system SQLite headers (libsqlite3-dev).
let package = Package(
  name: "TaskPriority",
  platforms: [.macOS(.v14), .iOS(.v17)],
  products: [
    .library(name: "TaskPriorityCore", targets: ["TaskPriorityCore"]),
    .library(name: "TaskPriorityStore", targets: ["TaskPriorityStore"]),
  ],
  dependencies: [
    .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0")
  ],
  targets: [
    .target(name: "TaskPriorityCore"),
    .target(
      name: "TaskPriorityStore",
      dependencies: ["TaskPriorityCore", .product(name: "GRDB", package: "GRDB.swift")]),
    .testTarget(name: "TaskPriorityCoreTests", dependencies: ["TaskPriorityCore"]),
    .testTarget(name: "TaskPriorityStoreTests", dependencies: ["TaskPriorityStore"]),
  ]
)
