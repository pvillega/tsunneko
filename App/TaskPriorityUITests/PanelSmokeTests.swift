import XCTest

/// Smoke tests for the menu-bar panel, on the fake data set at a fixed time.
///
/// Each launch gets a new data folder, so the sample data and the preferences start fresh, and
/// `TP_NOW` freezes the clock, so the panel shows the same state at any hour.
final class PanelSmokeTests: XCTestCase {
  /// Wednesday 9 December 2026, 10:00 in Madrid: after the standup, five hours before the
  /// sample's Quarterly planning at 15:00.
  static let now = "2026-12-09T10:00:00+01:00"

  override func setUp() {
    continueAfterFailure = false
  }

  /// Launches the app on fresh fake data at `now` and opens the menu-bar panel, which XCUITest
  /// sees as a dialog.
  @MainActor func openPanel() -> XCUIApplication {
    let app = XCUIApplication()
    app.launchEnvironment["TP_FAKE_DATA"] = "1"
    app.launchEnvironment["TP_DATA_DIR"] =
      NSTemporaryDirectory() + "tp-uitest-\(UUID().uuidString)"
    app.launchEnvironment["TP_NOW"] = Self.now
    app.launchEnvironment["TZ"] = "Europe/Madrid"
    app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    app.launch()
    let item = app.statusItems.firstMatch
    XCTAssertTrue(item.waitForExistence(timeout: 10))
    item.click()
    XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
    return app
  }

  /// The panel shows the state for `now`, not for the wall clock.
  @MainActor func testPanelShowsTheFixedTime() {
    let app = openPanel()
    let panel = app.dialogs.firstMatch
    XCTAssertTrue(panel.staticTexts["Daily planning is due"].exists)
    let timeline = panel.otherElements.matching(
      NSPredicate(format: "label BEGINSWITH 'Day timeline.'")
    ).firstMatch
    XCTAssertTrue(timeline.label.contains("2 commitments today."), timeline.label)
    XCTAssertTrue(timeline.label.contains("5 h 00 m until the next commitment."), timeline.label)
  }

  /// The panel's main-window button opens the main window.
  @MainActor func testMainWindowButtonOpensIt() {
    let app = openPanel()
    app.dialogs.firstMatch.buttons["Open the main window"].click()
    XCTAssertTrue(app.windows["main"].waitForExistence(timeout: 5))
  }

  /// The panel opens from the menu-bar item and closes with Escape, cycle after cycle.
  /// `TP_PANEL_CYCLES` sets the number of cycles (default 3); `xcodebuild` passes it to the test
  /// runner as `TEST_RUNNER_TP_PANEL_CYCLES`. Every cycle runs even after a failure, so a run
  /// reports how many opens and closes worked and how long a cycle took.
  @MainActor func testPanelOpensAndClosesRepeatedly() {
    let cycles = Int(ProcessInfo.processInfo.environment["TP_PANEL_CYCLES"] ?? "") ?? 3
    let app = openPanel()
    let item = app.statusItems.firstMatch
    let panel = app.dialogs.firstMatch
    app.typeKey(.escape, modifierFlags: [])
    XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
    var opened = 0
    var closed = 0
    let start = Date()
    for _ in 1...cycles {
      item.click()
      guard panel.waitForExistence(timeout: 5) else { continue }
      opened += 1
      app.typeKey(.escape, modifierFlags: [])
      if panel.waitForNonExistence(timeout: 5) {
        closed += 1
      } else {
        item.click()  // Close it another way, so the next cycle starts closed.
        _ = panel.waitForNonExistence(timeout: 5)
      }
    }
    let seconds = Date().timeIntervalSince(start) / Double(cycles)
    print(
      "Panel loop: opened \(opened) of \(cycles), closed \(closed) of \(cycles), "
        + "\(seconds.formatted(.number.precision(.fractionLength(1)))) s per cycle")
    XCTAssertEqual(opened, cycles, "Panel opens")
    XCTAssertEqual(closed, cycles, "Panel closes")
  }

  /// A captured task lands in the Inbox pane, and the pane's title counts it.
  @MainActor func testCaptureLandsInInbox() {
    let app = openPanel()
    let field = app.textFields.firstMatch
    field.click()
    field.typeText("Buy stamps\n")
    let inbox = app.radioButtons["Inbox (1)"]
    XCTAssertTrue(inbox.waitForExistence(timeout: 5))
    inbox.click()
    XCTAssertTrue(app.staticTexts["Buy stamps"].waitForExistence(timeout: 5))
  }
}
