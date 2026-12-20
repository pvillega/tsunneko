import XCTest

/// `performAccessibilityAudit()` on the menu-bar panel in its main states, on fake data at
/// `PanelSmokeTests.now`. The findings that remain are listed by name, in `everywhere` and for
/// each state; a finding not listed fails the test, and so does a listed one that has gone.
final class AccessibilityAuditTests: XCTestCase {
  /// Findings that remain in every state, by `name(_:)`. An entry ending in "…" matches names
  /// that start with it.
  static let everywhere: Set<String> = [
    // Reported against the panel's window as a whole, with no element to fix.
    "Parent/Child mismatch",
    // SwiftUI menus offer Show Menu rather than Press; VoiceOver still opens them.
    "Action is missing: Help",
    // Text on the panel's Liquid Glass, whose tint comes from the wallpaper. Changing these
    // colours is a design decision for the owner; so are the ones each test lists.
    "Contrast: Fake data",
    "Contrast: 20 reminders; …",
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

  /// Audits the app with the panel open. It fails on a finding that neither `everywhere` nor
  /// `known` lists, and on a listed one that no longer appears, so a fixed finding leaves the
  /// list. `state` names the attached list of findings.
  @MainActor func audit(_ app: XCUIApplication, _ state: String, known: Set<String> = [])
    throws
  {
    var names: [String] = []
    try app.performAccessibilityAudit { issue in
      names.append(Self.name(issue))
      return true
    }
    let attachment = XCTAttachment(string: names.joined(separator: "\n"))
    attachment.name = "Audit findings, \(state)"
    attachment.lifetime = .keepAlways
    add(attachment)
    let listed = Self.everywhere.union(known)
    let new = names.filter { name in !listed.contains { Self.matches($0, name) } }
    XCTAssertEqual(new, [], "new accessibility findings in \(state)")
    for entry in listed.sorted() where !names.contains(where: { Self.matches(entry, $0) }) {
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
      known: [
        "Action is missing: Change status",
        "Contrast: min free", "Contrast: Work", "Contrast: 5:00", "Contrast: h",
      ])
    panel.radioButtons["Today"].click()
    XCTAssertTrue(panel.staticTexts["Team standup"].waitForExistence(timeout: 5))
    try audit(
      app, "Today",
      known: [
        "Contrast: 0", "Contrast: Calendar", "Contrast: Personal · single actions",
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
    try audit(app, "Commitment", known: ["Contrast: Happening now"])
  }
}
