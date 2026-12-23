import XCTest

/// Shared steps for the flow tests: opening the panel, setting up, relaunching and moving the
/// frozen clock on.
enum Flow {
  /// Opens the menu-bar panel of a running app and returns it.
  @MainActor @discardableResult static func openPanel(_ app: XCUIApplication) -> XCUIElement {
    let item = app.statusItems.firstMatch
    XCTAssertTrue(item.waitForExistence(timeout: 10))
    item.click()
    let panel = app.dialogs.firstMatch
    XCTAssertTrue(panel.textFields.firstMatch.waitForExistence(timeout: 5))
    // Until the panel is key it is grey and the guide hasn't spoken (`WindowOpenObserver`). The
    // guide's bubble goes 8 seconds after it appears, and the click can return 5 seconds after
    // the panel opened, so this checks often rather than waiting on an expectation.
    let deadline = Date().addingTimeInterval(5)
    while !panel.identifier.hasPrefix("key "), Date() < deadline {
      Thread.sleep(forTimeInterval: 0.1)
    }
    XCTAssertTrue(
      panel.identifier.hasPrefix("key "), "The panel is not the key window: \(panel.identifier)")
    return panel
  }

  /// Closes the panel, which is how an action elsewhere happens with the menu closed.
  @MainActor static func closePanel(_ app: XCUIApplication) {
    app.typeKey(.escape, modifierFlags: [])
    XCTAssertTrue(app.dialogs.firstMatch.waitForNonExistence(timeout: 5))
  }

  /// Quits and starts the app again on the same data folder, without the launch window.
  @MainActor static func relaunch(_ app: XCUIApplication) {
    app.terminate()
    app.launchEnvironment["TP_OPEN"] = nil
    app.launch()
  }

  /// Picks `role` for the Reminders list `list` on the onboarding window's lists step.
  @MainActor static func choose(_ role: String, for list: String, in window: XCUIElement) {
    let row = window.outlineRows.containing(.staticText, identifier: list).firstMatch
    row.popUpButtons.firstMatch.click()
    window.menuItems[role].click()
    XCTAssertEqual(row.popUpButtons.firstMatch.value as? String, role)
  }

  /// Launches on fresh data with onboarding open at its lists step, gives the Work and Home
  /// lists their areas, applies, and closes the window: the shortest setup that gives Now tasks.
  @MainActor static func launchSetUp(_ environment: [String: String] = [:]) -> XCUIApplication {
    let app = PanelSmokeTests.launch(environment.merging(["TP_OPEN": "onboarding:lists"]) { $1 })
    let window = app.windows["onboarding"]
    XCTAssertTrue(window.waitForExistence(timeout: 10))
    choose("Area: Work", for: "Work", in: window)
    choose("Area: Personal", for: "Home", in: window)
    window.buttons["Next"].click()
    window.buttons["Next"].click()
    window.buttons["Apply"].click()
    let done = window.buttons["Done"]
    XCTAssertTrue(done.waitForExistence(timeout: 10), window.debugDescription)
    done.click()
    XCTAssertTrue(window.waitForNonExistence(timeout: 5))
    return app
  }

  /// Moves the app's clock, frozen by `TP_NOW`, on by `minutes` (`AppClock.advanceNotification`).
  @MainActor static func advanceClock(minutes: Int) {
    DistributedNotificationCenter.default().postNotificationName(
      Notification.Name("dev.pvillega.taskpriority.advanceClock"), object: "\(minutes)",
      userInfo: nil, deliverImmediately: true)
    // Delivery is asynchronous; the app handles it within a few milliseconds.
    Thread.sleep(forTimeInterval: 1)
  }

  /// Every line any guide can say when daily planning is finished, read from the packs in the
  /// source tree, so the guide tests recognise the reaction whichever line it picks.
  static let planningFinishedLines: Set<String> = {
    struct File: Decodable {
      struct Line: Decodable {
        let when: [String]?
        let text: String
      }
      let lines: [String: [Line]]
    }
    let packs = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("../../Sources/TaskPriorityGuide/Packs").standardized
    let files =
      (FileManager.default.enumerator(at: packs, includingPropertiesForKeys: nil)?
        .compactMap { $0 as? URL }.filter { $0.pathExtension == "json" }) ?? []
    var texts = Set<String>()
    for file in files {
      guard let data = try? Data(contentsOf: file),
        let lines = (try? JSONDecoder().decode(File.self, from: data))?.lines["ritualFinished"]
      else { continue }
      for line in lines {
        let when = Set(line.when ?? [])
        if when.contains("dailyPlanning") && !when.contains("skipped") { texts.insert(line.text) }
      }
    }
    return texts
  }()

  /// The guide's bubble in the panel: one element whose label is its text, then "Not today".
  /// Where a bubble must show, pass a longer `timeout`: the guide can take a few seconds after the
  /// panel opens. The short default keeps checks that may find no bubble fast.
  @MainActor static func bubble(_ panel: XCUIElement, timeout: TimeInterval = 2) -> String? {
    let button = panel.buttons.matching(NSPredicate(format: "label ENDSWITH ', Not today'"))
      .firstMatch
    guard button.waitForExistence(timeout: timeout) else { return nil }
    return String(button.label.dropLast(", Not today".count))
  }

  /// The title on the Now card: the text right after "Do this next".
  @MainActor static func nowTitle(_ panel: XCUIElement) -> String? {
    let texts = panel.staticTexts.allElementsBoundByIndex.map { $0.value as? String ?? $0.label }
    guard let index = texts.firstIndex(of: "Do this next") else { return nil }
    // Skips the minutes-free number and its caption when the card shows them.
    return texts[(index + 1)...].first { Int($0) == nil && $0 != "min free" }
  }
}

/// The panel's main flows, each on fresh fake data at `PanelSmokeTests.now` (10:00 on a
/// Wednesday). Each one relaunches on the same data folder afterwards, so a change that only
/// lived in memory fails.
final class FlowTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  /// Onboarding from the panel's Start button through Apply: the setup banner goes away and Now
  /// gets a task from the lists given an area, and both survive a relaunch.
  @MainActor func testOnboardingThroughApply() {
    let app = PanelSmokeTests.launch()
    var panel = Flow.openPanel(app)
    XCTAssertNil(Flow.nowTitle(panel))
    let banner = panel.staticTexts["Set up your areas, goals, lists and calendar."]
    XCTAssertTrue(banner.exists)
    // The ritual banner has a Start button too; the setup banner's is the first.
    panel.buttons.matching(identifier: "Start").firstMatch.click()
    let window = app.windows["onboarding"]
    XCTAssertTrue(window.waitForExistence(timeout: 5))
    XCTAssertTrue(window.staticTexts["Step 1 of 5: Areas"].exists)
    window.buttons["Next"].click()
    window.buttons["Continue to Reminders lists"].click()
    XCTAssertTrue(window.staticTexts["Step 3 of 5: Reminders lists"].waitForExistence(timeout: 5))
    Flow.choose("Area: Work", for: "Work", in: window)
    Flow.choose("Area: Personal", for: "Home", in: window)
    window.buttons["Next"].click()
    XCTAssertTrue(window.staticTexts["Step 4 of 5: Calendar"].waitForExistence(timeout: 5))
    window.buttons["Next"].click()
    XCTAssertTrue(
      window.staticTexts["Area Work; 4 reminders become next actions"].waitForExistence(
        timeout: 5), window.debugDescription)
    XCTAssertTrue(window.staticTexts["Area Personal; 4 reminders become next actions"].exists)
    window.buttons["Apply"].click()
    let done = window.buttons["Done"]
    XCTAssertTrue(done.waitForExistence(timeout: 10))
    XCTAssertTrue(
      window.staticTexts.matching(NSPredicate(format: "value CONTAINS 'Imported 8 reminders.'"))
        .firstMatch.exists, window.debugDescription)
    done.click()
    XCTAssertTrue(window.waitForNonExistence(timeout: 5))

    for _ in 0..<2 {
      panel = Flow.openPanel(app)
      XCTAssertFalse(panel.staticTexts["Set up your areas, goals, lists and calendar."].exists)
      XCTAssertEqual(Flow.nowTitle(panel), "Review Luis's pull request")
      Flow.relaunch(app)
    }
  }

  /// A captured task is still in the Inbox after a relaunch on the same data folder, and a fresh
  /// folder doesn't have it.
  @MainActor func testCaptureSurvivesARelaunchAndStaysInItsFolder() {
    let app = PanelSmokeTests.launch()
    var panel = Flow.openPanel(app)
    let field = panel.textFields.firstMatch
    field.click()
    field.typeText("Buy stamps\n")
    XCTAssertTrue(panel.radioButtons["Inbox (1)"].waitForExistence(timeout: 5))

    Flow.relaunch(app)
    panel = Flow.openPanel(app)
    panel.radioButtons["Inbox (1)"].click()
    XCTAssertTrue(panel.staticTexts["Buy stamps"].waitForExistence(timeout: 5))
    app.terminate()

    let fresh = PanelSmokeTests.launch()
    panel = Flow.openPanel(fresh)
    XCTAssertTrue(panel.radioButtons["Inbox"].exists)
    panel.radioButtons["Inbox"].click()
    XCTAssertFalse(panel.staticTexts["Buy stamps"].waitForExistence(timeout: 2))
  }

  /// Done on the Now card completes the task: Now moves on, the guide reacts, and the task stays
  /// done after a relaunch.
  @MainActor func testDoneCompletesTheTask() {
    let app = Flow.launchSetUp()
    var panel = Flow.openPanel(app)
    let task = "Review Luis's pull request"
    XCTAssertEqual(Flow.nowTitle(panel), task)
    panel.buttons["Done"].click()
    XCTAssertTrue(panel.staticTexts[task].waitForNonExistence(timeout: 5))
    let next = Flow.nowTitle(panel)
    XCTAssertNotNil(next, panel.debugDescription)
    XCTAssertNotNil(Flow.bubble(panel, timeout: 10), "the guide reacts to Done")

    Flow.relaunch(app)
    panel = Flow.openPanel(app)
    XCTAssertEqual(Flow.nowTitle(panel), next)
    panel.radioButtons["Today"].click()
    XCTAssertFalse(panel.staticTexts[task].waitForExistence(timeout: 2))
  }

  /// The Done that reaches 10 tasks earns Getting Things Done: the guide's one bubble for that
  /// Done names the badge instead of adding a second, and the badge shows earned in the
  /// Achievements tab after a relaunch.
  @MainActor func testTheDoneThatEarnsABadgeSpeaksOnceForIt() {
    // The sample has too few tasks Now picks during work hours, so add ten to its Work list.
    let app = PanelSmokeTests.launch(["TP_OPEN": "onboarding:lists"])
    XCTAssertTrue(app.windows["onboarding"].waitForExistence(timeout: 10))
    app.terminate()
    let file = URL(fileURLWithPath: app.launchEnvironment["TP_DATA_DIR"]!)
      .appendingPathComponent("fake-data.json")
    var data = (try? JSONSerialization.jsonObject(with: Data(contentsOf: file))) as! [String: Any]
    let extra: [Any] = (1...10).map { n -> [String: Any] in
      [
        "id": "rem-extra-\(n)", "listID": "list-work", "title": "Extra task \(n)", "notes": "",
        "isCompleted": false,
      ]
    }
    data["reminders"] = (data["reminders"] as! [Any]) + extra
    try! JSONSerialization.data(withJSONObject: data).write(to: file)
    app.launch()
    let window = app.windows["onboarding"]
    XCTAssertTrue(window.waitForExistence(timeout: 10))
    Flow.choose("Area: Work", for: "Work", in: window)
    Flow.choose("Area: Personal", for: "Home", in: window)
    window.buttons["Next"].click()
    window.buttons["Next"].click()
    window.buttons["Apply"].click()
    let done = window.buttons["Done"]
    XCTAssertTrue(done.waitForExistence(timeout: 10), window.debugDescription)
    done.click()
    XCTAssertTrue(window.waitForNonExistence(timeout: 5))

    let panel = Flow.openPanel(app)
    var unlock: String?
    for _ in 0..<12 {
      guard panel.buttons["Done"].waitForExistence(timeout: 5) else { break }
      panel.buttons["Done"].click()
      // The unlock follows the Done's commit within a moment.
      let deadline = Date().addingTimeInterval(3)
      while unlock == nil, Date() < deadline {
        if let text = Flow.bubble(panel, timeout: 0.5), text.contains("Getting Things Done") {
          unlock = text
        }
      }
      if unlock != nil { break }
    }
    XCTAssertNotNil(unlock, "the guide names the badge the Done earned")
    let bubbles = panel.buttons.matching(NSPredicate(format: "label ENDSWITH ', Not today'"))
    XCTAssertEqual(bubbles.count, 1, "one bubble for the Done and its badge")
    let bubbleShot = XCTAttachment(screenshot: panel.screenshot())
    bubbleShot.name = "The unlock's bubble"
    bubbleShot.lifetime = .keepAlways
    add(bubbleShot)

    Flow.relaunch(app)
    Flow.openPanel(app).buttons["Open the main window"].click()
    let main = app.windows["main"]
    XCTAssertTrue(main.waitForExistence(timeout: 5))
    main.outlines.staticTexts["Achievements"].click()
    let tile = main.buttons["Getting Things Done"]
    XCTAssertTrue(tile.waitForExistence(timeout: 5), main.debugDescription)
    XCTAssertTrue((tile.value as? String)?.hasPrefix("Tier 1 of 8") == true, "\(tile.value ?? "")")
    tile.click()
    let sheet = main.sheets.firstMatch
    XCTAssertTrue(sheet.staticTexts["Getting Things Done"].waitForExistence(timeout: 5))
    let attachment = XCTAttachment(screenshot: sheet.screenshot())
    attachment.name = "Getting Things Done after the 10th Done"
    attachment.lifetime = .keepAlways
    add(attachment)
    sheet.buttons["Done"].click()
  }

  /// Drop, from the Now card's Change status menu, removes the task for good.
  @MainActor func testDropRemovesTheTask() {
    let app = Flow.launchSetUp()
    var panel = Flow.openPanel(app)
    let task = "Review Luis's pull request"
    XCTAssertEqual(Flow.nowTitle(panel), task)
    panel.menuButtons["Change status"].click()
    app.menuItems["Drop"].click()
    XCTAssertTrue(panel.staticTexts[task].waitForNonExistence(timeout: 5))
    let next = Flow.nowTitle(panel)
    XCTAssertNotNil(next, panel.debugDescription)

    Flow.relaunch(app)
    panel = Flow.openPanel(app)
    XCTAssertEqual(Flow.nowTitle(panel), next)
    panel.radioButtons["Today"].click()
    XCTAssertFalse(panel.staticTexts[task].waitForExistence(timeout: 2))
  }

  /// Snooze for an hour hides the task, with the note, through a relaunch, and Now picks it again
  /// once the hour is up.
  @MainActor func testSnoozeHidesTheTaskForAnHour() {
    let app = Flow.launchSetUp()
    var panel = Flow.openPanel(app)
    let task = "Review Luis's pull request"
    XCTAssertEqual(Flow.nowTitle(panel), task)
    // The guide's bubble goes after 8 seconds and the panel shrinks; clicking the popover while
    // that happened lost the click on a satellite, so wait for it and for the panel to settle.
    let bubble = panel.buttons.matching(NSPredicate(format: "label ENDSWITH ', Not today'"))
      .firstMatch
    XCTAssertTrue(bubble.waitForNonExistence(timeout: 10))
    Thread.sleep(forTimeInterval: 1)
    panel.buttons["Snooze…"].click()
    let popover = app.popovers.firstMatch
    XCTAssertTrue(popover.waitForExistence(timeout: 5))
    let note = popover.textFields.firstMatch
    note.click()
    note.typeText("Read up to the tests")
    // Link-style buttons.
    popover.descendants(matching: .any)["For an hour"].click()
    XCTAssertTrue(panel.staticTexts[task].waitForNonExistence(timeout: 5))
    XCTAssertNotNil(Flow.nowTitle(panel), panel.debugDescription)

    Flow.relaunch(app)
    panel = Flow.openPanel(app)
    XCTAssertNotEqual(Flow.nowTitle(panel), task)
    Flow.closePanel(app)
    Flow.advanceClock(minutes: 60)
    panel = Flow.openPanel(app)
    XCTAssertEqual(Flow.nowTitle(panel), task)
    XCTAssertTrue(panel.staticTexts["Read up to the tests"].exists, panel.debugDescription)
  }

  /// Skip on a commitment that has taken over Now ends it, also after a relaunch.
  @MainActor func testSkipEndsTheCommitment() {
    // 15:05, five minutes into the sample's Quarterly planning.
    let app = PanelSmokeTests.launch(["TP_NOW": "2026-12-09T15:05:00+01:00"])
    var panel = Flow.openPanel(app)
    XCTAssertTrue(panel.staticTexts["Happening now"].exists)
    XCTAssertTrue(panel.staticTexts["Quarterly planning"].exists)
    panel.buttons["Skip"].click()
    XCTAssertTrue(panel.staticTexts["Happening now"].waitForNonExistence(timeout: 5))
    XCTAssertFalse(panel.staticTexts["Quarterly planning"].exists)

    Flow.relaunch(app)
    panel = Flow.openPanel(app)
    XCTAssertFalse(panel.staticTexts["Happening now"].exists)
    XCTAssertFalse(panel.staticTexts["Quarterly planning"].exists)
  }

  /// A ritual banner's Start opens that ritual; finishing it closes the window and the banner.
  /// Before setup no area has hours, so daily planning says there is no capacity this week
  /// (formatting that infinite load used to stop the app).
  @MainActor func testRitualBannerStartsTheRitual() {
    let app = PanelSmokeTests.launch()
    var panel = Flow.openPanel(app)
    XCTAssertTrue(panel.staticTexts["Daily planning is due"].exists)
    startDailyPlanning(app, panel)
    XCTAssertTrue(
      app.windows["ritual"].staticTexts["This week has no hours available for planned work."]
        .exists)
    finishRitual(app)

    for _ in 0..<2 {
      panel = Flow.openPanel(app)
      XCTAssertFalse(panel.staticTexts["Daily planning is due"].exists)
      Flow.relaunch(app)
    }
  }

  /// The panel's Settings button opens Settings at its first tab.
  @MainActor func testSettingsButtonOpensSettings() {
    let app = PanelSmokeTests.launch()
    Flow.openPanel(app).buttons["Settings"].click()
    let window = app.windows["com_apple_SwiftUI_Settings_window"]
    XCTAssertTrue(window.waitForExistence(timeout: 5))
    XCTAssertEqual(window.title, "General")
    XCTAssertFalse(app.dialogs.firstMatch.exists, "the panel closes")
  }

  /// A reaction to something done with the menu closed waits for the next opening, for just
  /// under two hours.
  @MainActor func testGuideReactionWaitsUnderTwoHours() {
    XCTAssertEqual(reactionAfterPlanning(waiting: 119), true)
  }

  /// At two hours the waiting reaction is dropped.
  @MainActor func testGuideReactionExpiresAtTwoHours() {
    XCTAssertNotEqual(reactionAfterPlanning(waiting: 120), true)
  }

  /// Finishes daily planning from its banner, waits `minutes` with the menu closed, opens the
  /// panel and says whether the guide's bubble is its reaction to the planning.
  @MainActor func reactionAfterPlanning(waiting minutes: Int) -> Bool? {
    XCTAssertFalse(Flow.planningFinishedLines.isEmpty)
    let app = Flow.launchSetUp()
    startDailyPlanning(app, Flow.openPanel(app))
    finishRitual(app)
    Flow.advanceClock(minutes: minutes)
    let panel = Flow.openPanel(app)
    let timeline = panel.descendants(matching: .any).matching(
      NSPredicate(format: "label BEGINSWITH 'Day timeline.'")
    ).firstMatch
    // Five hours to the 15:00 planning at 10:00, so the clock did move on.
    let left = 300 - minutes
    XCTAssertTrue(
      timeline.label.contains(String(format: "%d h %02d m until", left / 60, left % 60)),
      timeline.label)
    let text = Flow.bubble(panel)
    let attachment = XCTAttachment(string: text ?? "no bubble")
    attachment.name = "Bubble after \(minutes) min"
    attachment.lifetime = .keepAlways
    add(attachment)
    return text.map(Flow.planningFinishedLines.contains)
  }

  @MainActor func startDailyPlanning(_ app: XCUIApplication, _ panel: XCUIElement) {
    // The banner's Start is the last one; the setup banner, when shown, has the first.
    let starts = panel.buttons.matching(identifier: "Start")
    starts.element(boundBy: starts.count - 1).click()
    let window = app.windows["ritual"]
    XCTAssertTrue(window.waitForExistence(timeout: 5))
    XCTAssertTrue(window.staticTexts["Daily planning"].exists, window.debugDescription)
    XCTAssertFalse(app.dialogs.firstMatch.exists, "the panel closes")
  }

  /// Clicks the ritual's own Done, the last one under the calendar's Done and Skip buttons.
  @MainActor func finishRitual(_ app: XCUIApplication) {
    let window = app.windows["ritual"]
    let dones = window.buttons.matching(identifier: "Done")
    dones.element(boundBy: dones.count - 1).click()
    XCTAssertTrue(window.waitForNonExistence(timeout: 5))
  }
}
