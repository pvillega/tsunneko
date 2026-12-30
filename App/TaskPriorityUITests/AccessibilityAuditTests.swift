import XCTest

/// `performAccessibilityAudit()` on the menu-bar panel in its main states, on fake data at
/// `PanelSmokeTests.now`. The findings that remain are listed by name. A finding not listed fails
/// the test. Findings from the app itself (`everywhere` and each state's `known`) must still
/// appear, so a fixed one leaves the list; findings that depend on the machine
/// (`mayAppearEverywhere`) need not.
final class AccessibilityAuditTests: XCTestCase {
  /// App findings in every state, by `name(_:)`.
  static let everywhere: Set<String> = [
    // Reported against the panel's window as a whole, with no element to fix.
    "Parent/Child mismatch",
    // SwiftUI menus offer Show Menu rather than Press; VoiceOver still opens them.
    "Action is missing: Help",
    "Action is missing: More…",
  ]

  /// Machine-dependent findings that may appear in every state. An entry ending in "…" matches
  /// names that start with it.
  static let mayAppearEverywhere: Set<String> = [
    // Primary text on the panel's Liquid Glass: the top banner cards and the status line. Glass
    // takes its tint from the wallpaper, and Mac satellites flag a different subset on each
    // machine, while the audit's own screenshot of each shows near-black text on light glass,
    // about 11.5:1.
    "Contrast: 20 reminders; …",
    "Contrast: Set up your areas, goals, lists and calendar.",
    "Contrast: 2 of your lists have nothing left to do.",
    "Contrast: Daily planning is due",
    // Text on the Margin panel's paper. A Mac satellite flags these in every run, while the
    // audit's screen recording shows them dark on white, and darkening Meridian's greys to
    // #323846 didn't clear them.
    "Contrast: Wed, Dec 9 · …",
    "Contrast: Work · First in your work plan",
    "Contrast: Quarterly planning, …",
    "Contrast: No next action is available. Clarify the inbox or enjoy the break.",
    "Contrast: Started 3:00…",
    "Contrast: Only your log changes. Calendar stays untouched.",
    // The Inbox eyebrow, flagged while the capture's Undo notice shows, though the audit's
    // recording shows indigo on near-white (about 6.5:1).
    "Contrast: Inbox · …",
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
  @MainActor func audit(_ app: XCUIApplication, _ state: String, known: Set<String> = []) throws {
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
    let listed = required.union(Self.mayAppearEverywhere)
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
    XCTAssertNotNil(Flow.bubble(panel, timeout: 10), "the guide's bubble is part of the audit")
    try audit(app, "Now with a task", known: ["Action is missing: Change status"])
    panel.radioButtons["Today"].click()
    XCTAssertTrue(panel.staticTexts["Team standup"].waitForExistence(timeout: 5))
    try audit(
      app, "Today",
      known: [
        // The standup is over, so its row is dimmed on purpose. The time formatter puts a
        // narrow no-break space before AM.
        "Contrast: 9:30\u{202F}AM", "Contrast: Team standup",
      ])
  }

  @MainActor func testPanelDuringACommitment() throws {
    let app = PanelSmokeTests.launch(["TP_NOW": "2026-12-09T15:05:00+01:00"])
    let panel = Flow.openPanel(app)
    XCTAssertTrue(panel.staticTexts["Happening now"].exists)
    try audit(app, "Commitment")
  }
}
