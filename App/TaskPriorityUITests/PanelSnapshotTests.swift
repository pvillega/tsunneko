import AppKit
import XCTest

/// Screenshots of the menu-bar panel, light and dark, compared with the baselines in
/// `__Snapshots__/PanelSnapshotTests/`. The panel is Liquid Glass, which renders blank in a test's
/// own process, so these are real screenshots of the running app (`XCUIElement.screenshot()`).
///
/// Glass takes its tint from the desktop wallpaper, so baselines belong to the machine image that
/// recorded them. This runner is sandboxed: it reads baselines in the source tree but cannot write
/// them, so each new screenshot (in record mode, or when it doesn't match) is attached to the result
/// bundle as `PanelBaseline-<test>.<appearance>`, and `App/Scripts/extract-panel-baselines` copies
/// those into place. A failed comparison doesn't stop the test, so both appearances are checked.
/// Recording follows swift-snapshot-testing's `SNAPSHOT_TESTING_RECORD=all`, but the package itself
/// is not linked here: Xcode 27.1 makes Swift Testing, which it imports, unavailable in UI tests.
final class PanelSnapshotTests: XCTestCase {
  /// Wednesday 9 December 2026 in Madrid, as in `PanelSmokeTests`.
  static func day(_ time: String, tomorrow: Bool = false) -> String {
    "2026-12-\(tomorrow ? 10 : 9)T\(time):00+01:00"
  }

  /// Launches the app on fake data at `now` in `appearance`, set up as onboarding would unless
  /// `setUp` is false, and opens the panel. `folder` reuses a data folder from an earlier launch.
  @MainActor func openPanel(
    at now: String, _ appearance: String, pane: String? = nil, setUp: Bool = true,
    folder: String = NSTemporaryDirectory() + "tp-uitest-\(UUID().uuidString)"
  ) -> XCUIElement {
    let app = XCUIApplication()
    app.launchEnvironment["TP_FAKE_DATA"] = "1"
    app.launchEnvironment["TP_DATA_DIR"] = folder
    app.launchEnvironment["TP_NOW"] = now
    app.launchEnvironment["TP_APPEARANCE"] = appearance
    if let pane { app.launchEnvironment["TP_PANE"] = pane }
    if setUp { app.launchEnvironment["TP_SETUP"] = "sample" }
    app.launchEnvironment["TZ"] = "Europe/Madrid"
    app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    // The capture field has focus; a blinking caret would differ from one screenshot to the next.
    app.launchArguments += [
      "-NSTextInsertionPointBlinkPeriodOn", "100000", "-NSTextInsertionPointBlinkPeriodOff", "1",
    ]
    app.launch()
    let item = app.statusItems.firstMatch
    XCTAssertTrue(item.waitForExistence(timeout: 10))
    // The first opening decides what the guide says, so open only once the sample is set up.
    if setUp {
      let ready = URL(fileURLWithPath: folder).appendingPathComponent("sample-ready").path
      let deadline = Date().addingTimeInterval(20)
      while !FileManager.default.fileExists(atPath: ready), Date() < deadline {
        Thread.sleep(forTimeInterval: 0.2)
      }
      XCTAssertTrue(FileManager.default.fileExists(atPath: ready), "The sample was not set up")
    }
    item.click()
    XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5), "The panel did not open")
    return app.dialogs.firstMatch
  }

  /// The panel's state as the app reports it: `key <n>` while it is the key window for the nth
  /// time, `inactive <n>` once it no longer is (`WindowOpenObserver`), and whether the guide's
  /// bubble shows.
  @MainActor func state(_ panel: XCUIElement) -> String {
    let bubble = panel.buttons.matching(NSPredicate(format: "label ENDSWITH ', Not today'"))
      .firstMatch.exists
    return "\(panel.identifier), \(bubble ? "with" : "without") the guide's bubble"
  }

  /// A screenshot of the panel after its open animation settles, or nil when the panel was not
  /// in its first key session with the guide's bubble as `bubble` says, before and after the
  /// capture. When another app's window takes focus, the panel stays open but turns grey, and
  /// its bubble goes; when the panel becomes key again, the guide speaks as if it had just
  /// opened, and may stay quiet. The bubble also goes 8 seconds after it appears. The discarded
  /// screenshot is attached.
  @MainActor func capture(_ panel: XCUIElement, bubble: Bool) -> NSImage? {
    let ready = "key 1, \(bubble ? "with" : "without") the guide's bubble"
    let deadline = Date().addingTimeInterval(5)
    while state(panel) != ready, Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
    Thread.sleep(forTimeInterval: 1)
    let before = state(panel)
    let image = panel.screenshot().image
    let after = state(panel)
    if before == ready, after == ready { return image }
    let discarded = XCTAttachment(image: image)
    discarded.name = "Discarded capture: \(before), then \(after)"
    discarded.lifetime = .keepAlways
    add(discarded)
    return nil
  }

  /// Compares `image` with `<test>.<appearance>.png`.
  @MainActor func assertPanel(
    _ image: NSImage, _ appearance: String,
    file: StaticString = #filePath, testName: String = #function, line: UInt = #line
  ) {
    let name =
      testName.replacingOccurrences(of: "\\W+", with: "-", options: .regularExpression)
      .replacingOccurrences(of: "^-|-$", with: "", options: .regularExpression)
      + ".\(appearance).png"
    let path = "__Snapshots__/PanelSnapshotTests/\(name)"
    let baseline = URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
      .appendingPathComponent(path)

    func attach() {
      let attachment = XCTAttachment(image: image)
      // With its .png, so the result bundle keeps the .light or .dark in its exported name.
      attachment.name = "PanelBaseline-" + name
      attachment.lifetime = .keepAlways
      add(attachment)
    }
    if ProcessInfo.processInfo.environment["SNAPSHOT_TESTING_RECORD"] == "all" {
      attach()
      return
    }
    guard let data = try? Data(contentsOf: baseline), let reference = NSImage(data: data) else {
      attach()
      XCTFail("No baseline at \(path). Record it on a Mac satellite (AGENTS.md).", line: line)
      return
    }
    if let failure = ScreenComparison.mismatch(reference.cgImage, image.cgImage) {
      attach()
      if reference.cgImage.width == image.cgImage.width,
        reference.cgImage.height == image.cgImage.height
      {
        let difference = XCTAttachment(
          data: ScreenComparison.png(ScreenComparison.difference(reference.cgImage, image.cgImage)),
          uniformTypeIdentifier: "public.png")
        difference.name = "Difference from \(path)"
        difference.lifetime = .keepAlways
        add(difference)
      }
      XCTFail("\(path): \(failure)", line: line)
    }
  }

  /// Checks the panel in light and then dark mode, each on a new launch, with the guide's bubble
  /// unless `bubble` is false.
  @MainActor func assertPanels(
    bubble: Bool = true,
    file: StaticString = #filePath, testName: String = #function, line: UInt = #line,
    _ open: (String) -> XCUIElement
  ) {
    for appearance in ["light", "dark"] {
      // A capture the panel's state spoiled is taken again on a new launch, up to three times.
      var image: NSImage?
      for _ in 1...3 where image == nil { image = capture(open(appearance), bubble: bubble) }
      guard let image else {
        XCTFail(
          "The panel was not ready to capture in 3 launches, \(appearance)",
          line: line)
        continue
      }
      assertPanel(image, appearance, file: file, testName: testName, line: line)
    }
  }

  /// At 10:00 Now shows a task, under the Daily planning banner.
  @MainActor func testNowWithTask() {
    assertPanels { openPanel(at: Self.day("10:00"), $0) }
  }

  /// Eight minutes before Quarterly planning at 15:00, the heads-up card counts down under the task.
  @MainActor func testHeadsUp() {
    assertPanels { openPanel(at: Self.day("14:52"), $0) }
  }

  /// Tomorrow's workshop at 10:00 takes over at its leave-by time, 09:35 with 25 minutes of travel.
  /// The sample is built around the first launch, so the second launch, a day later, reuses its
  /// data folder.
  @MainActor func testTimeToGo() {
    assertPanels(bubble: false) { appearance in
      let folder = NSTemporaryDirectory() + "tp-uitest-\(UUID().uuidString)"
      _ = openPanel(at: Self.day("10:00"), appearance, folder: folder)
      XCUIApplication().terminate()
      return openPanel(
        at: Self.day("09:50", tomorrow: true), appearance, setUp: false, folder: folder)
    }
  }

  /// Before onboarding there is nothing to do, and the panel offers setup.
  @MainActor func testNothingToDo() {
    assertPanels(bubble: false) { openPanel(at: Self.day("10:00"), $0, setUp: false) }
  }

  @MainActor func testToday() {
    assertPanels { openPanel(at: Self.day("10:00"), $0, pane: "today") }
  }

  @MainActor func testInbox() {
    assertPanels { openPanel(at: Self.day("10:00"), $0, pane: "inbox") }
  }

  /// A missing small icon fails the comparison. At this size, swift-snapshot-testing's
  /// `precision: 0.995` would let about 4,900 pixels change, so an icon could vanish unnoticed.
  @MainActor func testMissingIconFails() {
    let panel = openPanel(at: Self.day("10:00"), "light")
    Thread.sleep(forTimeInterval: 1)
    let screenshot = panel.screenshot().image.cgImage
    XCTAssertNil(ScreenComparison.mismatch(screenshot, screenshot))

    // Paint the 26-point Settings button in the colour at its corner, the glass behind it, as if
    // its icon were gone.
    let scale = CGFloat(screenshot.width) / panel.frame.width
    let button = panel.buttons["Settings"].frame
    let x0 = Int(((button.minX - panel.frame.minX) * scale).rounded())
    let y0 = Int(((button.minY - panel.frame.minY) * scale).rounded())
    let side = Int((button.width * scale).rounded())
    var bytes = ScreenComparison.rgba(screenshot)
    func pixel(_ x: Int, _ y: Int) -> Range<Int> {
      (y * screenshot.width + x) * 4..<(y * screenshot.width + x) * 4 + 4
    }
    let corner = Array(bytes[pixel(x0, y0)])
    for y in y0..<y0 + side {
      for x in x0..<x0 + side { bytes.replaceSubrange(pixel(x, y), with: corner) }
    }
    let withoutIcon = ScreenComparison.image(
      rgba: bytes, width: screenshot.width, height: screenshot.height)
    let changed = ScreenComparison.changedPixels(screenshot, withoutIcon).count
    // Under precision 0.995's allowance, so that setting would have passed it.
    XCTAssertLessThan(changed, screenshot.width * screenshot.height / 200)
    XCTAssertNotNil(
      ScreenComparison.mismatch(screenshot, withoutIcon),
      "Erasing the Settings icon changed \(changed) pixels and still matched")
  }

  /// At 17:40 the Shutdown ritual is due.
  @MainActor func testShutdownBanner() {
    assertPanels { openPanel(at: Self.day("17:40"), $0) }
  }
}
