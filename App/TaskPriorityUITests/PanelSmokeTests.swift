import TaskPriorityCore
import TaskPriorityIPC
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

  /// Launches the app on fresh fake data at `now`, with `environment` added to its launch
  /// environment, such as the switches in `LaunchOptions`. Calling `launch()` again on the result
  /// relaunches it on the same data folder.
  @MainActor static func launch(_ environment: [String: String] = [:]) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchEnvironment["TP_FAKE_DATA"] = "1"
    app.launchEnvironment["TP_DATA_DIR"] =
      NSTemporaryDirectory() + "tp-uitest-\(UUID().uuidString)"
    app.launchEnvironment["TP_NOW"] = Self.now
    app.launchEnvironment["TZ"] = "Europe/Madrid"
    app.launchEnvironment.merge(environment) { $1 }
    app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    app.launch()
    return app
  }

  /// Launches the app on fresh fake data at `now` and opens the menu-bar panel, which XCUITest
  /// sees as a dialog.
  @MainActor func openPanel(_ environment: [String: String] = [:]) -> XCUIApplication {
    let app = Self.launch(environment)
    let item = app.statusItems.firstMatch
    XCTAssertTrue(item.waitForExistence(timeout: 10))
    item.click()
    XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
    return app
  }

  /// MCP calls run at `now` too, so the stats tool counts through the frozen day.
  @MainActor func testMCPUsesTheFixedTime() throws {
    // The test runner is sandboxed, so the socket goes in its own temporary folder, under a
    // two-letter name: a Unix socket path must be under 104 bytes, and this one is 90 plus the
    // user name.
    let folder = NSTemporaryDirectory() + UUID().uuidString.prefix(2)
    let app = Self.launch(["TP_DATA_DIR": folder])
    XCTAssertTrue(app.statusItems.firstMatch.waitForExistence(timeout: 10))
    let client = IPCClient(path: folder + "/" + IPCSocket.fileName, timeoutSeconds: 10)
    var response: IPCResponse?
    for _ in 0..<20 {
      do {
        response = try client.send(.stats(StatsRequest(period: .week)))
        break
      } catch IPCError.pathTooLong(let path) {
        return XCTFail("The socket path is too long for a Unix socket: \(path)")
      } catch {
        Thread.sleep(forTimeInterval: 0.5)
      }
    }
    guard case .stats(let stats) = try XCTUnwrap(response) else {
      return XCTFail("stats failed: \(String(describing: response))")
    }
    XCTAssertEqual(stats.countedThrough, "2026-12-09")
  }

  /// The panel shows the state for `now`, not for the wall clock.
  @MainActor func testPanelShowsTheFixedTime() {
    let app = openPanel()
    let panel = app.dialogs.firstMatch
    XCTAssertTrue(panel.staticTexts["Daily planning is due"].exists)
    let timeline = panel.descendants(matching: .any).matching(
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

  /// `TP_APPEARANCE` sets the panel's appearance, whatever the system's: the dark panel is much
  /// darker than the light one.
  @MainActor func testAppearanceSwitchSetsThePanelAppearance() {
    var brightness: [String: Double] = [:]
    for appearance in ["light", "dark"] {
      let app = openPanel(["TP_APPEARANCE": appearance])
      let shot = app.dialogs.firstMatch.screenshot()
      let attachment = XCTAttachment(screenshot: shot)
      attachment.name = "Panel, \(appearance)"
      attachment.lifetime = .keepAlways
      add(attachment)
      brightness[appearance] = Self.meanBrightness(of: shot.image)
      app.terminate()
    }
    let light = brightness["light"]!
    let dark = brightness["dark"]!
    // On a satellite the glass, tinted by the wallpaper, measured 0.72 light and 0.48 dark;
    // without the switch both launches look the same.
    XCTAssertGreaterThan(light - dark, 0.15, "light \(light), dark \(dark)")
  }

  /// `TP_PANE` picks the pane the panel opens on.
  @MainActor func testPaneSwitchPicksThePane() {
    let app = openPanel(["TP_PANE": "today"])
    // The segmented control's selected button has the value 1.
    let panes = app.dialogs.firstMatch.radioButtons
    XCTAssertEqual(panes["Today"].value as? Int, 1)
    XCTAssertEqual(panes["Now"].value as? Int, 0)
  }

  /// The mean of an image's red, green and blue values, from 0 (black) to 1 (white).
  static func meanBrightness(of image: NSImage) -> Double {
    let side = 32
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    let context = CGContext(
      data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .medium
    let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
    var total = 0
    for index in pixels.indices where index % 4 != 3 { total += Int(pixels[index]) }
    return Double(total) / Double(side * side * 3 * 255)
  }
}
