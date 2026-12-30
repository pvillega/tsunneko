// swift-tools-version: 6.0
import PackageDescription

// Platform-independent core logic (models, prioritization, scheduling rules) and
// the SQLite store. Keep Apple-only frameworks (EventKit, SwiftUI, AppKit, UIKit)
// out of this package so `swift test` runs on Linux orbs as well as on macOS.
// On Linux, GRDB needs the system SQLite headers (libsqlite3-dev).
let package = Package(
  name: "TaskPriority",
  platforms: [.macOS(.v15), .iOS(.v18)],
  products: [
    .library(name: "TaskPriorityCore", targets: ["TaskPriorityCore"]),
    .library(name: "TaskPriorityStore", targets: ["TaskPriorityStore"]),
    // EventKit adapter and the fake data set debug builds use; the EventKit parts are macOS-only.
    .library(name: "TaskPriorityApple", targets: ["TaskPriorityApple"]),
    // The app's local socket for tp-mcp (D3).
    .library(name: "TaskPriorityIPC", targets: ["TaskPriorityIPC"]),
    // Stdio MCP server bundled in the app; forwards every tool call to the app (R2-Q10).
    .executable(name: "tp-mcp", targets: ["tp-mcp"]),
    // Estimates and duplicate detection with Apple's on-device model on macOS.
    .library(name: "TaskPriorityIntelligence", targets: ["TaskPriorityIntelligence"]),
    // Estimates and duplicate batches through Codex. The personal build links it; the Mac App
    // Store build does not.
    .library(name: "TaskPriorityCodex", targets: ["TaskPriorityCodex"]),
    // The guide mascot: what it says and when. Mascots are data packs under Packs/.
    .library(name: "TaskPriorityGuide", targets: ["TaskPriorityGuide"]),
    // What the user owns: mascots, Supporter years and their picks, tips. StoreKit stays in the app.
    .library(name: "TaskPriorityPurchases", targets: ["TaskPriorityPurchases"]),
  ],
  dependencies: [
    .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
    // Official MCP Swift SDK (D4). Pre-1.0, so pinned exactly.
    .package(url: "https://github.com/modelcontextprotocol/swift-sdk", exact: "1.0.0"),
    // Generated-input tests for the invariants target only. Pinned exactly so a seed keeps replaying.
    .package(url: "https://github.com/x-sheep/swift-property-based", exact: "2.1.0"),
  ],
  targets: [
    .target(name: "TaskPriorityCore"),
    .target(
      name: "TaskPriorityStore",
      dependencies: ["TaskPriorityCore", .product(name: "GRDB", package: "GRDB.swift")]),
    // TravelTime.swift reads a private Calendar property, so only the personal app compiles it
    // (App/project.yml); the Mac App Store build never contains it.
    .target(
      name: "TaskPriorityApple", dependencies: ["TaskPriorityCore", "TaskPriorityStore"],
      exclude: ["TravelTime.swift"]),
    .target(name: "TaskPriorityIPC", dependencies: ["TaskPriorityCore", "TaskPriorityStore"]),
    .executableTarget(
      name: "tp-mcp",
      dependencies: [
        "TaskPriorityCore", "TaskPriorityIPC", .product(name: "MCP", package: "swift-sdk"),
      ]),
    .target(name: "TaskPriorityIntelligence", dependencies: ["TaskPriorityCore"]),
    .target(
      name: "TaskPriorityCodex", dependencies: ["TaskPriorityCore", "TaskPriorityIntelligence"]),
    .target(
      name: "TaskPriorityGuide", dependencies: ["TaskPriorityCore"], resources: [.copy("Packs")]),
    .target(name: "TaskPriorityPurchases"),
    // Runs the model-comparison fixture through the providers (plan M6).
    .executableTarget(
      name: "tp-eval", dependencies: ["TaskPriorityIntelligence", "TaskPriorityCodex"]),
    .testTarget(
      name: "TaskPriorityIntelligenceTests",
      dependencies: ["TaskPriorityIntelligence", "TaskPriorityCodex"]),
    .testTarget(name: "TaskPriorityCoreTests", dependencies: ["TaskPriorityCore"]),
    .testTarget(name: "TaskPriorityGuideTests", dependencies: ["TaskPriorityGuide"]),
    .testTarget(name: "TaskPriorityPurchasesTests", dependencies: ["TaskPriorityPurchases"]),
    .testTarget(
      name: "TaskPriorityStoreTests", dependencies: ["TaskPriorityStore"],
      resources: [.copy("ShippedStats.csv")]),
    .testTarget(name: "TaskPriorityIPCTests", dependencies: ["TaskPriorityIPC"]),
    .testTarget(name: "TaskPriorityAppleTests", dependencies: ["TaskPriorityApple"]),
    // Rules taken from the requirements, each tagged with its requirement ID, run on generated
    // inputs. Change a rule only when its requirement changes; see the README in the target.
    .testTarget(
      name: "TaskPriorityInvariants",
      dependencies: [
        "TaskPriorityCore", "TaskPriorityStore",
        .product(name: "PropertyBased", package: "swift-property-based"),
      ],
      exclude: ["README.md"]),
  ]
)
