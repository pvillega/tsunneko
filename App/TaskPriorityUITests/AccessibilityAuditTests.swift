import XCTest

/// `performAccessibilityAudit()` on the menu-bar panel in its main states, on fake data at
/// `PanelSmokeTests.now`. The findings that remain are listed by name. A finding not listed fails
/// the test. Findings from the app itself (`everywhere` and each state's `known`) must still
/// appear, so a fixed one leaves the list; findings that depend on the machine (`mayAppear`) need
/// not.
final class AccessibilityAuditTests: XCTestCase {
  /// App findings in every state, by `name(_:)`.
  static let everywhere: Set<String> = [
    // Reported against the panel's window as a whole, with no element to fix.
    "Parent/Child mismatch",
    // SwiftUI menus offer Show Menu rather than Press; VoiceOver still opens them.
    "Action is missing: Help",
  ]

  /// Machine-dependent findings that may appear in every state. An entry ending in "…" matches
  /// names that start with it.
  static let mayAppearEverywhere: Set<String> = [
    // Text on the panel's Liquid Glass. Glass takes its tint from the wallpaper, so each machine
    // flags a slightly different set; each test lists the union of a satellite's and GitHub's
    // runner's. Changing these colours is a design decision for the owner.
    "Contrast: Fake data",
    "Contrast: 20 reminders; …",
    // Primary text on the top banner cards. Satellites flag a different subset on each machine,
    // while the audit's own screenshot of each shows near-black text on light glass, about 11.5:1.
    "Contrast: Set up your areas, goals, lists and calendar.",
    "Contrast: 2 of your lists have nothing left to do.",
    "Contrast: Daily planning is due",
    // macOS 27.0 (GitHub's runner) shows a system emoji & symbols control beside the focused
    // capture field; macOS 27.2 doesn't.
    "Element has no description",
    "Element has no description: emoji & symbols",
    "Action is missing: emoji & symbols",
  ]

  /// The finding's kind, with both contrast levels as one, and the element's label, title or
  /// text when it has one.
  static func name(_ issue: XCUIAccessibilityAuditIssue) -> String {
    let kind =
      issue.auditType == .contrast ? "Contrast" : issue.compactDescription
    guard let element = issue.element else { return kind }
    let text = [element.label, element.title, element.value as? String ?? ""]
      .first { !$0.isEmpty }
    return text.map { "\(kind): \($0)" } ?? kind
  }

  static func matches(_ entry: String, _ name: String) -> Bool {
    entry == name || (entry.hasSuffix("…") && name.hasPrefix(entry.dropLast()))
  }

  /// Audits the app with the panel open. It fails on a finding no list names, and on an app
  /// finding (`everywhere`, `known`) that no longer appears. `state` names the attached list of
  /// findings.
  @MainActor func audit(
    _ app: XCUIApplication, _ state: String, known: Set<String> = [],
    mayAppear: Set<String> = []
  ) throws {
    var names: [String] = []
    try app.performAccessibilityAudit { issue in
      names.append(Self.name(issue))
      return true
    }
    let attachment = XCTAttachment(string: names.joined(separator: "\n"))
    attachment.name = "Audit findings, \(state)"
    attachment.lifetime = .keepAlways
    add(attachment)
    let required = Self.everywhere.union(known)
    let listed = required.union(Self.mayAppearEverywhere).union(mayAppear)
    let new = names.filter { name in !listed.contains { Self.matches($0, name) } }
    XCTAssertEqual(new, [], "new accessibility findings in \(state)")
    for entry in required.sorted() where !names.contains(where: { Self.matches(entry, $0) }) {
      XCTFail(
        "Known accessibility issue no longer reported in \(state); remove it from the list: \(entry)"
      )
    }
  }

  @MainActor func testPanelBeforeSetup() throws {
    let app = PanelSmokeTests.launch()
    let panel = Flow.openPanel(app)
    try audit(app, "Now before setup")
    let field = panel.textFields.firstMatch
    field.click()
    field.typeText("Buy stamps\n")
    panel.radioButtons["Inbox (1)"].click()
    XCTAssertTrue(panel.staticTexts["Buy stamps"].waitForExistence(timeout: 5))
    try audit(app, "Inbox")
  }

  @MainActor func testPanelAfterSetup() throws {
    let app = Flow.launchSetUp()
    let panel = Flow.openPanel(app)
    XCTAssertNotNil(Flow.nowTitle(panel))
    XCTAssertNotNil(Flow.bubble(panel), "the guide's bubble is part of the audit")
    try audit(
      app, "Now with a task",
      known: ["Action is missing: Change status"],
      mayAppear: [
        "Contrast: min free", "Contrast: Work", "Contrast: 5:00", "Contrast: h",
        "Contrast: First in your work plan",
      ])
    panel.radioButtons["Today"].click()
    XCTAssertTrue(panel.staticTexts["Team standup"].waitForExistence(timeout: 5))
    try audit(
      app, "Today",
      mayAppear: [
        "Contrast: 0", "Contrast: %", "Contrast: free today", "Contrast: in meetings",
        "Contrast: planned load", "Contrast: Calendar", "Contrast: Personal · single actions",
        // The standup is over, so its row is dimmed on purpose. The time formatter puts a
        // narrow no-break space before AM.
        "Contrast: 9:30\u{202F}AM", "Contrast: Team standup",
        "Contrast: in 5:00h",
      ])
  }

  @MainActor func testPanelDuringACommitment() throws {
    let app = PanelSmokeTests.launch(["TP_NOW": "2026-12-09T15:05:00+01:00"])
    let panel = Flow.openPanel(app)
    XCTAssertTrue(panel.staticTexts["Happening now"].exists)
    try audit(
      app, "Commitment", mayAppear: ["Contrast: Happening now", "Contrast: Started 3:00…"])
  }
}
