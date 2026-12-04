// swift-tools-version: 6.0
import PackageDescription

// Platform-independent core logic (models, prioritization, scheduling rules).
// Keep Apple-only frameworks (EventKit, SwiftUI, AppKit, UIKit) out of this
// package so `swift test` runs on Linux orbs as well as on macOS.
let package = Package(
  name: "TaskPriority",
  platforms: [.macOS(.v14), .iOS(.v17)],
  products: [
    .library(name: "TaskPriorityCore", targets: ["TaskPriorityCore"])
  ],
  targets: [
    .target(name: "TaskPriorityCore"),
    .testTarget(name: "TaskPriorityCoreTests", dependencies: ["TaskPriorityCore"]),
  ]
)
