import XCTest

/// `TP_OPEN` opens a window at launch, at the tab or step it names, without clicking through the
/// panel. Snapshot and flow tests use it to reach their screens.
final class LaunchWindowTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  /// Launches the app with `TP_OPEN` set to `target` and returns the window it opened, after
  /// attaching a screenshot of it.
  @MainActor func open(_ target: String, window id: String) -> XCUIElement {
    let app = PanelSmokeTests.launch(["TP_OPEN": target])
    let window = app.windows[id]
    XCTAssertTrue(window.waitForExistence(timeout: 10), app.debugDescription)
    let attachment = XCTAttachment(screenshot: window.screenshot())
    attachment.name = target
    attachment.lifetime = .keepAlways
    add(attachment)
    return window
  }

  @MainActor func testOpensTheMainWindowAtATab() {
    let window = open("main:board", window: "main")
    XCTAssertEqual(window.title, "Projects board")
  }

  /// The Achievements tab lists the visible badges and none of the surprises not yet earned.
  @MainActor func testOpensTheAchievementsTab() {
    let window = open("main:achievements", window: "main")
    XCTAssertEqual(window.title, "Achievements")
    XCTAssertTrue(window.buttons["First Light"].waitForExistence(timeout: 5))
    XCTAssertFalse(window.buttons["Black Cat"].exists)
    XCTAssertFalse(window.staticTexts["Surprises"].exists)
  }

  @MainActor func testOpensSettingsAtATab() {
    let window = open("settings:lists", window: "com_apple_SwiftUI_Settings_window")
    XCTAssertEqual(window.title, "Lists")
  }

  @MainActor func testOpensOnboardingAtAStep() {
    let window = open("onboarding:apply", window: "onboarding")
    // The sample data hides the optional linking step, so this is the fifth of five.
    XCTAssertTrue(window.staticTexts["Step 5 of 5: Preview and apply"].exists)
    XCTAssertTrue(window.buttons["Apply"].exists)
  }

  @MainActor func testOpensARitual() {
    let window = open("ritual:weeklyReview", window: "ritual")
    XCTAssertTrue(window.staticTexts["Weekly Review"].exists, window.debugDescription)
  }

  @MainActor func testOpensHelpAtATopic() {
    let window = open("help:glossary", window: "help")
    XCTAssertTrue(window.staticTexts["Glossary"].exists, window.debugDescription)
  }
}
