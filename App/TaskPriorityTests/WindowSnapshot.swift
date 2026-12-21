import AppKit
import SnapshotTesting
import SwiftUI
import XCTest

@testable import TaskPriority

/// The model every window snapshot renders: the fake data set built around Wednesday
/// 9 December 2026, 10:00 in Madrid, the same time as the panel tests, in a new data folder, and
/// set up as onboarding would (`setUpSample()`).
///
/// The app reads `TP_NOW`, `TP_DATA_DIR` and the preferences suite once, on first use. While it
/// hosts these tests it builds no model of its own (`AppEntry`), so setting them here, before the
/// first use, freezes them for the whole run.
@MainActor enum Fixture {
  static let now = "2026-12-09T10:00:00+01:00"

  static let model = makeModel()

  private static func makeModel() -> AppModel {
    setenv("TP_FAKE_DATA", "1", 1)
    setenv("TP_NOW", now, 1)
    // A fixed path, emptied first: Settings › Data shows it.
    let folder = "/tmp/TaskPriority-Snapshots"
    try? FileManager.default.removeItem(atPath: folder)
    setenv("TP_DATA_DIR", folder, 1)
    setenv("TZ", "Europe/Madrid", 1)
    tzset()
    NSTimeZone.resetSystemTimeZone()
    // Preferences belong to the data folder, which is the same path every run, so clear what an
    // earlier run left, such as which calendar entries onboarding already prefilled.
    for key in UserDefaults.app.dictionaryRepresentation().keys {
      UserDefaults.app.removeObject(forKey: key)
    }
    let model = AppModel()
    Task { @MainActor in
      while model.lastSync == nil { try await Task.sleep(for: .milliseconds(50)) }
      await model.setUpSample()
    }
    // Set up once its two inbox items, the last step, are in.
    func ready() -> Bool { model.inbox.count == 2 }
    let deadline = Date().addingTimeInterval(30)
    while !ready(), Date() < deadline {
      RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    precondition(ready(), "The sample was not set up within 30 seconds")
    return model
  }
}

/// Window pages are not Liquid Glass, so they render correctly in the test's process. The menu-bar
/// panel is, and renders blank here, so its snapshots are screenshots in `TaskPriorityUITests`.
extension XCTestCase {
  /// Compares `view` at `size` points, in light and then dark mode, with the baselines
  /// `<test>.light.png` and `<test>.dark.png` in `__Snapshots__/<file>/`.
  @MainActor func assertWindow(
    _ view: some View, size: CGSize,
    file: StaticString = #filePath, testName: String = #function, line: UInt = #line
  ) {
    for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
      // Pages without a background of their own, such as Settings tabs and Help, sit on the
      // window's background, as they do in a real window.
      let host = NSHostingView(
        rootView: view.frame(width: size.width, height: size.height)
          .background(Color(nsColor: .windowBackgroundColor)))
      host.frame = CGRect(origin: .zero, size: size)
      host.appearance = NSAppearance(named: appearance)
      // A window gives the view a backing scale and lets lists and split views lay out.
      let window = NSWindow(
        contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
      window.appearance = NSAppearance(named: appearance)
      // sRGB, not the screen's profile, which differs between Mac satellites and shifted colours.
      window.colorSpace = .sRGB
      window.contentView = host
      host.layoutSubtreeIfNeeded()
      settle(host)
      var strategy = Snapshotting<NSView, NSImage>.image(size: size)
      strategy.diffing = .screen
      assertSnapshot(
        of: host as NSView, as: strategy, named: name, file: file, testName: testName, line: line)
      window.contentView = nil
    }
  }

  /// Waits, up to 5 seconds, until two renders 0.2 seconds apart are the same, so work a screen
  /// starts when it appears, such as onboarding's preview, has shown.
  @MainActor private func settle(_ view: NSView) {
    func render() -> Data {
      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
      view.cacheDisplay(in: view.bounds, to: rep)
      return Data(bytes: rep.bitmapData!, count: rep.bytesPerRow * rep.pixelsHigh)
    }
    var last = render()
    let deadline = Date().addingTimeInterval(5)
    while Date() < deadline {
      RunLoop.main.run(until: Date().addingTimeInterval(0.2))
      let next = render()
      if next == last { return }
      last = next
    }
  }
}
