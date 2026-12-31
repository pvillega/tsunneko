#!/usr/bin/env python3
"""Tests for .github/scripts/test-integrity.

Each test builds a small temporary git repository with SHA-256 object IDs, like this
one, commits Swift fixtures to it and runs the script on those commits as CI does.
Run with `python3 .github/scripts/test_test_integrity.py`; CI runs it in the
"Swift (Linux)" workflow.

This file lives under .github/scripts/ because the script skips that folder when it
looks for snapshot record mode, which these fixtures mention.
"""

import os
import shutil
import subprocess
import sys
import tempfile
import textwrap
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().with_name("test-integrity")

# The panel smoke tests as they were when the XCTest count bug was found: the three
# tests have 3, 1 and 2 assertions, and the helper's 2 assertions belong to no test.
PANEL_SMOKE_TESTS = textwrap.dedent("""\
    import XCTest

    final class PanelSmokeTests: XCTestCase {
      @MainActor func openPanel(_ environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        XCTAssertTrue(app.statusItems.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
        return app
      }

      @MainActor func testPanelShowsTheFixedTime() {
        let panel = openPanel().dialogs.firstMatch
        XCTAssertTrue(panel.staticTexts["Daily planning is due"].exists)
        XCTAssertTrue(panel.label.contains("2 commitments today."), panel.label)
        XCTAssertTrue(panel.label.contains("5 h 00 m until the next commitment."), panel.label)
      }

      @MainActor func testMainWindowButtonOpensIt() {
        let app = openPanel()
        app.dialogs.firstMatch.buttons["Open the main window"].click()
        XCTAssertTrue(app.windows["main"].waitForExistence(timeout: 5))
      }

      @MainActor func testCaptureLandsInInbox() {
        let app = openPanel()
        app.textFields.firstMatch.typeText("Buy stamps\\n")
        XCTAssertTrue(app.radioButtons["Inbox (1)"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Buy stamps"].waitForExistence(timeout: 5))
      }
    }
    """)

# Snapshot tests whose only checks are helper calls: one window snapshot, one panel check in a
# trailing closure, and a test with two snapshots from swift-snapshot-testing.
SNAPSHOT_TESTS = textwrap.dedent("""\
    import SnapshotTesting
    import XCTest

    final class WindowSnapshotTests: XCTestCase {
      func assertWindow(_ view: some View, size: CGSize) {
        assertSnapshot(of: view, as: .image(size: size))
      }

      func testMainBoard() { assertWindow(BoardView(model: model), size: Self.pageSize) }

      func testPanels() {
        assertPanels { openPanel($0) }
      }

      func testHelp() {
        assertSnapshot(of: help, as: .image)
        verifySnapshot(of: glossary, as: .image)
      }
    }
    """)

RECURRENCE_RULE_TESTS = textwrap.dedent("""\
    import Testing

    struct RecurrenceRuleTests {
      @Test func readsEachPart() {
        #expect(parse("FREQ=DAILY").frequency == .daily)
        #expect(parse("FREQ=DAILY;INTERVAL=2").interval == 2)
      }

      @Test func readsUntilAsAWholeDay() {
        #expect(parse("UNTIL=20261231").until != nil)
      }

      @Test func rejectsWhatEventKitCannotBuild() {
        #expect(parse("FREQ=SECONDLY") == nil)
      }

      @Test func roundTripsEventKitRules() {
        #expect(parse("FREQ=WEEKLY").text == "FREQ=WEEKLY")
      }
    }
    """)

FAKE_BRIDGE_TESTS = textwrap.dedent("""\
    import Testing

    struct FakeBridgeTests {
      @Test func savesTasks() {
        #expect(FakeBridge().save("Buy stamps"))
      }

      @Test func restoreKeepsRepeatRules() {
        let bridge = FakeBridge()
        #expect(bridge.restore().first?.rule == "FREQ=DAILY")
      }
    }
    """)

ENGINE_TESTS = textwrap.dedent("""\
    import Testing

    struct EngineTests {
      @Test(arguments: ["Buy stamps", "Call Ana"]) func picksTheOldestTask(title: String) {
        let engine = Engine(tasks: [title])
        #expect(engine.now == title)
        #expect(engine.queue.count == 1)
      }
    }
    """)

# A takeover test in the style of NowViewScenarios: the fixture puts the check exactly at
# leave-by, so moving it changes what the test proves without touching its expectations.
NOW_VIEW_SCENARIOS = textwrap.dedent("""\
    import Testing

    struct NowViewScenarios {
      static let travel = 10
      static let early = -5

      @Test func appointmentTakesOverAtLeaveBy() {
        // Leave-by is 14:50: the 15:00 dentist minus 10 minutes of travel.
        let dentist = Commitment(title: "Dentist", start: Week.at(0, 15), travel: Self.travel)
        let view = NowView(at: Week.at(0, 14, 50), commitments: [dentist])
        #expect(pickedTitle(view) == "commitment: Dentist")
        #expect(view.minutesUntilLeave == 0)
      }
    }
    """)

PROJECT_YML = textwrap.dedent("""\
    name: TaskPriority
    schemes:
      TaskPriority:
        build:
          targets:
            TaskPriority: all
        test:
          testTargets: [TaskPriorityUITests]
    targets:
      TaskPriority:
        type: application
        platform: macOS
      TaskPriorityUITests:
        type: bundle.ui-testing
        platform: macOS
        sources: [TaskPriorityUITests]
    """)


class Repo:
    """A temporary git repository with SHA-256 object IDs and no user or system config."""

    def __init__(self, case):
        self.path = Path(tempfile.mkdtemp(prefix="test-integrity-"))
        case.addCleanup(shutil.rmtree, self.path)
        self.env = {k: v for k, v in os.environ.items()
                    if not k.startswith("GIT_") and k not in ("GITHUB_STEP_SUMMARY", "TEST_INTEGRITY_DECLARED")}
        self.env.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
                        GIT_AUTHOR_NAME="Test", GIT_AUTHOR_EMAIL="test@example.com",
                        GIT_COMMITTER_NAME="Test", GIT_COMMITTER_EMAIL="test@example.com")
        self.git("init", "-q", "--object-format=sha256", "-b", "main")

    def git(self, *args):
        result = subprocess.run(["git", *args], cwd=self.path, env=self.env, capture_output=True, text=True)
        if result.returncode != 0:
            raise AssertionError(f"git {' '.join(args)} failed: {result.stderr}")
        return result.stdout.strip()

    def commit(self, message, write=None, delete=()):
        """Write and delete files, commit everything, and return the new commit ID."""
        for path, text in (write or {}).items():
            file = self.path / path
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text(text)
        for path in delete:
            (self.path / path).unlink()
        self.git("add", "-A")
        self.git("commit", "-q", "--allow-empty", "-m", message)
        return self.git("rev-parse", "HEAD")

    def check(self, *revisions, declared_file=None):
        """Run the script as CI does; return its exit status and report."""
        env = dict(self.env)
        if declared_file:
            env["TEST_INTEGRITY_DECLARED"] = str(declared_file)
        result = subprocess.run([sys.executable, str(SCRIPT), *revisions],
                                cwd=self.path, env=env, capture_output=True, text=True)
        return result.returncode, result.stdout + result.stderr


class TestIntegrityTests(unittest.TestCase):
    def setUp(self):
        self.repo = Repo(self)
        self.base = self.repo.commit("Add the app", {
            "Package.swift": 'let package = Package(targets: [.testTarget(name: "TaskPriorityCoreTests")])\n',
            "App/project.yml": PROJECT_YML,
            ".github/workflows/swift-linux.yml": "name: Swift (Linux)\n",
            "Tests/TaskPriorityCoreTests/EngineTests.swift": ENGINE_TESTS,
        })

    def assertFails(self, *revisions):
        code, report = self.repo.check(*revisions)
        self.assertEqual(code, 1, report)
        return report

    def assertPasses(self, *revisions):
        code, report = self.repo.check(*revisions)
        self.assertEqual(code, 0, report)
        return report

    def test_counts_xctest_assertions_per_test_function(self):
        # aff7111: the pattern matched the `(` of `func testX(`, so each test got the next
        # test's assertions: 1, 2 and no entry instead of 3, 1 and 2.
        path = "App/TaskPriorityUITests/PanelSmokeTests.swift"
        added = self.repo.commit("Add panel smoke tests", {path: PANEL_SMOKE_TESTS})
        report = self.assertPasses(added)
        self.assertIn("Added test `PanelSmokeTests.testPanelShowsTheFixedTime` (3 expectations)", report)
        self.assertIn("Added test `PanelSmokeTests.testMainWindowButtonOpensIt` (1 expectation)", report)
        self.assertIn("Added test `PanelSmokeTests.testCaptureLandsInInbox` (2 expectations)", report)

        weakened = PANEL_SMOKE_TESTS.replace(
            '    XCTAssertTrue(app.staticTexts["Buy stamps"].waitForExistence(timeout: 5))\n', "")
        self.assertNotEqual(weakened, PANEL_SMOKE_TESTS)
        report = self.assertFails(self.repo.commit("Drop a check", {path: weakened}))
        self.assertIn("`PanelSmokeTests.testCaptureLandsInInbox` has fewer expectations: 2 → 1", report)
        self.assertNotIn("testMainWindowButtonOpensIt` has fewer", report)

    def test_snapshot_helper_calls_count_as_expectations(self):
        # Before, these tests had no expectations, so deleting a snapshot passed unreported.
        path = "App/TaskPriorityTests/WindowSnapshotTests.swift"
        report = self.assertPasses(self.repo.commit("Add snapshots", {path: SNAPSHOT_TESTS}))
        self.assertIn("Added test `WindowSnapshotTests.testMainBoard` (1 expectation)", report)
        self.assertIn("Added test `WindowSnapshotTests.testPanels` (1 expectation)", report)
        self.assertIn("Added test `WindowSnapshotTests.testHelp` (2 expectations)", report)

        weakened = SNAPSHOT_TESTS.replace("    verifySnapshot(of: glossary, as: .image)\n", "").replace(
            "assertWindow(BoardView(model: model), size: Self.pageSize)", "_ = BoardView(model: model)")
        report = self.assertFails(self.repo.commit("Drop two snapshots", {path: weakened}))
        self.assertIn("`WindowSnapshotTests.testHelp` has fewer expectations: 2 → 1", report)
        self.assertIn("`WindowSnapshotTests.testMainBoard` has fewer expectations: 1 → 0", report)
        self.assertNotIn("testPanels` has fewer", report)

    def test_removed_expectation_in_a_helper_fails(self):
        # The tests still call assertWindow and openPanel, but the helpers no longer check anything.
        snapshots = "App/TaskPriorityTests/WindowSnapshotTests.swift"
        panel = "App/TaskPriorityUITests/PanelSmokeTests.swift"
        start = self.repo.commit("Add tests", {snapshots: SNAPSHOT_TESTS, panel: PANEL_SMOKE_TESTS})
        for path, source, old, new in [
            (snapshots, SNAPSHOT_TESTS, "    assertSnapshot(of: view, as: .image(size: size))\n", ""),
            (panel, PANEL_SMOKE_TESTS, "XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))",
             "_ = app.textFields.firstMatch.waitForExistence(timeout: 5)"),
        ]:
            with self.subTest(path=path):
                self.repo.git("reset", "-q", "--hard", start)
                self.assertIn(old, source)
                report = self.assertFails(self.repo.commit("Simplify", {path: source.replace(old, new)}))
                self.assertIn(f"Removed or rewrote 1 expectation outside the tests in `{path}`", report)
                self.assertIn(f"- {old.strip()}", report)

    def test_added_or_reformatted_helper_expectations_pass(self):
        path = "App/TaskPriorityUITests/PanelSmokeTests.swift"
        self.repo.commit("Add panel smoke tests", {path: PANEL_SMOKE_TESTS})
        edited = PANEL_SMOKE_TESTS
        for old, new in [
            ("XCTAssertTrue(app.statusItems.firstMatch.waitForExistence(timeout: 10))",
             "XCTAssertTrue(\n      app.statusItems.firstMatch.waitForExistence(timeout: 10),\n    )"),
            ("    return app\n", "    XCTAssertTrue(app.dialogs.firstMatch.exists)\n    return app\n"),
        ]:
            self.assertIn(old, edited)
            edited = edited.replace(old, new)
        report = self.assertPasses(self.repo.commit("Check the panel opens", {path: edited}))
        self.assertNotIn("outside the tests", report)

        # A new parameter changes the helper's declaration, which is not an expectation.
        snapshots = "App/TaskPriorityTests/WindowSnapshotTests.swift"
        self.repo.commit("Add snapshots", {snapshots: SNAPSHOT_TESTS})
        widened = SNAPSHOT_TESTS.replace("func assertWindow(_ view: some View, size: CGSize)",
                                         "func assertWindow(_ view: some View, size: CGSize, dark: Bool = false)")
        self.assertNotEqual(widened, SNAPSHOT_TESTS)
        report = self.assertPasses(self.repo.commit("Add a parameter", {snapshots: widened}))
        self.assertNotIn("outside the tests", report)

    def test_removed_tests_fail_and_are_each_listed(self):
        # Like c653867, which deleted RecurrenceRuleTests.swift and one FakeBridge test
        # while adding a test elsewhere.
        recurrence = "Tests/TaskPriorityStoreTests/RecurrenceRuleTests.swift"
        bridge = "Tests/TaskPriorityAppleTests/FakeBridgeTests.swift"
        self.repo.commit("Add store tests", {recurrence: RECURRENCE_RULE_TESTS, bridge: FAKE_BRIDGE_TESTS})
        without_restore = FAKE_BRIDGE_TESTS.split("\n\n  @Test func restoreKeepsRepeatRules")[0] + "\n}\n"
        engine = ENGINE_TESTS.replace("}\n}\n", "}\n\n  @Test func countsDown() {\n    #expect(true == true)\n  }\n}\n")
        report = self.assertFails(self.repo.commit(
            "Restyle the other windows",
            {bridge: without_restore, "Tests/TaskPriorityCoreTests/EngineTests.swift": engine},
            delete=[recurrence]))
        self.assertIn(f"Deleted test file `{recurrence}` (4 tests)", report)
        for test in ["FakeBridgeTests.restoreKeepsRepeatRules", "RecurrenceRuleTests.readsEachPart",
                     "RecurrenceRuleTests.readsUntilAsAWholeDay", "RecurrenceRuleTests.rejectsWhatEventKitCannotBuild",
                     "RecurrenceRuleTests.roundTripsEventKitRules"]:
            self.assertIn(f"Removed test `{test}`", report)
        self.assertNotIn("Removed test `FakeBridgeTests.savesTasks`", report)
        self.assertIn('- #expect(bridge.restore().first?.rule == "FREQ=DAILY")', report)
        self.assertIn("Added test `EngineTests.countsDown` (1 expectation)", report)

    def test_fewer_swift_testing_expectations_fail(self):
        weakened = ENGINE_TESTS.replace("    #expect(engine.queue.count == 1)\n", "")
        report = self.assertFails(self.repo.commit(
            "Simplify", {"Tests/TaskPriorityCoreTests/EngineTests.swift": weakened}))
        self.assertIn("`EngineTests.picksTheOldestTask` has fewer expectations: 2 → 1", report)

    def test_weakened_expectation_with_the_same_count_fails_unless_declared(self):
        path = "Tests/TaskPriorityCoreTests/EngineTests.swift"
        weakened = ENGINE_TESTS.replace("engine.queue.count == 1", "engine.queue.count >= 0")
        report = self.assertFails(self.repo.commit("Loosen", {path: weakened}))
        self.assertIn("`EngineTests.picksTheOldestTask` changed what it checks: 1 expectation rewritten; "
                      "values 1 → 0", report)
        self.assertIn("- #expect(engine.queue.count == 1)\n+ #expect(engine.queue.count >= 0)", report)

        self.repo.git("reset", "-q", "--hard", self.base)
        report = self.assertPasses(self.repo.commit(
            "Loosen\n\nExpectation-Change: EngineTests.swift — R-NOW-2 lets the queue be empty", {path: weakened}))
        self.assertIn("**Declared:**", report)

    def test_moved_fixture_value_in_a_test_fails(self):
        # The expectations stay word for word; only the time the test looks at moves off leave-by.
        path = "Tests/TaskPriorityCoreTests/NowViewScenarios.swift"
        self.repo.commit("Add Now scenarios", {path: NOW_VIEW_SCENARIOS})
        later = NOW_VIEW_SCENARIOS.replace("Week.at(0, 14, 50)", "Week.at(0, 14, 55)")
        report = self.assertFails(self.repo.commit("Tidy", {path: later}))
        self.assertIn("`NowViewScenarios.appointmentTakesOverAtLeaveBy` changed what it checks: values 50 → 55", report)
        self.assertNotIn("Changed values outside the tests", report)

    def test_changed_fixture_value_outside_the_tests_fails(self):
        path = "Tests/TaskPriorityCoreTests/NowViewScenarios.swift"
        self.repo.commit("Add Now scenarios", {path: NOW_VIEW_SCENARIOS})
        for old, new in [("travel = 10", "travel = 5"), ("early = -5", "early = 5")]:
            with self.subTest(old=old):
                report = self.assertFails(self.repo.commit("Tidy", {path: NOW_VIEW_SCENARIOS.replace(old, new)}))
                self.assertIn(f"Changed values outside the tests in `{path}`, such as fixtures and helpers: "
                              f"{old.split(' = ')[1]} → {new.split(' = ')[1]}", report)
                self.assertNotIn("changed what it checks", report)
                self.repo.git("reset", "-q", "--hard", "HEAD~1")

    def test_new_tests_added_expectations_and_refactors_pass(self):
        path = "Tests/TaskPriorityCoreTests/NowViewScenarios.swift"
        self.repo.commit("Add Now scenarios", {path: NOW_VIEW_SCENARIOS})
        # Reformat an expectation, edit a comment's numbers, move a line, and add a check.
        refactored = NOW_VIEW_SCENARIOS
        for old, new in [
            ('    #expect(pickedTitle(view) == "commitment: Dentist")\n',
             '    #expect(\n      pickedTitle(view) == "commitment: Dentist",\n    )\n'),
            ("the 15:00 dentist minus 10 minutes of travel", "the dentist at three less the travel time"),
            ("    #expect(view.minutesUntilLeave == 0)\n",
             "    #expect(view.minutesUntilLeave == 0)\n    #expect(view.headsUp == nil)\n"),
            ("  static let travel = 10\n  static let early = -5\n", "  static let early = -5\n  static let travel = 10\n"),
        ]:
            self.assertIn(old, refactored)
            refactored = refactored.replace(old, new)
        added = refactored.replace("}\n}\n", "}\n\n  @Test func nothingToDoShowsRest() {\n"
                                   "    #expect(pickedTitle(NowView(at: Week.at(0, 9))) == \"rest\")\n  }\n}\n")
        report = self.assertPasses(self.repo.commit("Add a check and a test", {path: added}))
        self.assertIn("Edited `NowViewScenarios.appointmentTakesOverAtLeaveBy`, 2 → 3 expectations", report)
        self.assertIn("Added test `NowViewScenarios.nothingToDoShowsRest` (1 expectation)", report)
        self.assertNotIn("- #expect", report)

    def test_changed_argument_list_fails(self):
        edited = ENGINE_TESTS.replace('["Buy stamps", "Call Ana"]', '["Buy stamps"]')
        report = self.assertFails(self.repo.commit(
            "Fewer cases", {"Tests/TaskPriorityCoreTests/EngineTests.swift": edited}))
        self.assertIn("Changed the argument list of `EngineTests.picksTheOldestTask`", report)

    def test_rename_fails_unless_declared_and_stays_listed(self):
        renamed = ENGINE_TESTS.replace("picksTheOldestTask", "picksTheOldestOpenTask")
        path = "Tests/TaskPriorityCoreTests/EngineTests.swift"
        report = self.assertFails(self.repo.commit("Rename", {path: renamed}))
        self.assertIn("Removed test `EngineTests.picksTheOldestTask`", report)

        self.repo.git("reset", "-q", "--hard", self.base)
        report = self.assertPasses(self.repo.commit(
            "Rename\n\nExpectation-Change: EngineTests.picksTheOldestTask — renamed to say it skips done tasks",
            {path: renamed}))
        self.assertIn("**Declared:**", report)
        self.assertIn("Removed test `EngineTests.picksTheOldestTask` (" + path + "). Trailer: "
                      "EngineTests.picksTheOldestTask — renamed to say it skips done tasks", report)
        self.assertIn("Added test `EngineTests.picksTheOldestOpenTask` (2 expectations)", report)

    def test_trailer_without_a_reason_does_not_declare(self):
        renamed = ENGINE_TESTS.replace("picksTheOldestTask", "picksTheOldestOpenTask")
        self.assertFails(self.repo.commit(
            "Rename\n\nExpectation-Change: EngineTests.picksTheOldestTask",
            {"Tests/TaskPriorityCoreTests/EngineTests.swift": renamed}))

    def test_removing_the_ui_test_target_fails(self):
        project = PROJECT_YML.replace("    test:\n      testTargets: [TaskPriorityUITests]\n", "")
        project = project.split("  TaskPriorityUITests:\n")[0]
        report = self.assertFails(self.repo.commit("Drop UI tests", {"App/project.yml": project}))
        self.assertIn("Changed a test setting in `App/project.yml`", report)

    def test_removing_a_package_test_target_fails(self):
        report = self.assertFails(self.repo.commit(
            "Drop tests", {"Package.swift": "let package = Package(targets: [])\n"}))
        self.assertIn("Removed test target `TaskPriorityCoreTests` from Package.swift", report)

    def test_excluding_files_from_a_package_test_target_fails(self):
        # Excluding a file stops its tests from compiling while the target and file stay.
        excluded = 'let package = Package(targets: [.testTarget(name: "TaskPriorityCoreTests", exclude: ["EngineTests.swift"])])\n'
        report = self.assertFails(self.repo.commit("Faster tests", {"Package.swift": excluded}))
        self.assertIn("Changed test target `TaskPriorityCoreTests` in Package.swift", report)
        self.repo.git("reset", "-q", "--hard", self.base)
        self.assertPasses(self.repo.commit("Add a fixture file", {
            "Package.swift": 'let package = Package(targets: [\n  .testTarget(\n    name: "TaskPriorityCoreTests",'
                             ' resources: [.copy("Shipped.csv")]),\n])\n'}))

    def test_switching_a_test_off_from_inside_its_file_fails(self):
        path = "App/TaskPriorityUITests/PanelSmokeTests.swift"
        start = self.repo.commit("Add panel smoke tests", {path: PANEL_SMOKE_TESTS})
        cases = {
            "early return": ("    let app = openPanel()\n    app.textFields",
                             "    let app = openPanel()\n    return\n    app.textFields",
                             "New skip marker in `PanelSmokeTests.testCaptureLandsInInbox`"),
            "if false": ('    XCTAssertTrue(app.windows["main"].waitForExistence(timeout: 5))\n',
                         '    if false { XCTAssertTrue(app.windows["main"].waitForExistence(timeout: 5)) }\n',
                         "New skip marker in `PanelSmokeTests.testMainWindowButtonOpensIt`"),
            "invokeTest": ("final class PanelSmokeTests: XCTestCase {\n",
                           "final class PanelSmokeTests: XCTestCase {\n  override func invokeTest() {}\n",
                           f"New skip or known-issue marker in `{path}`"),
            "superclass": (": XCTestCase {", ": NSObject {",
                           "`PanelSmokeTests.testCaptureLandsInInbox`'s class inherits `NSObject` instead of `XCTestCase`"),
            "parameter": ("func testCaptureLandsInInbox() {", "func testCaptureLandsInInbox(_ off: Int = 0) {",
                          "Changed the parameters of `PanelSmokeTests.testCaptureLandsInInbox`"),
        }
        for name, (old, new, finding) in cases.items():
            with self.subTest(name):
                self.repo.git("reset", "-q", "--hard", start)
                self.assertIn(old, PANEL_SMOKE_TESTS)
                report = self.assertFails(self.repo.commit(name, {path: PANEL_SMOKE_TESTS.replace(old, new)}))
                self.assertIn(finding, report)

    def test_loosening_the_window_snapshot_strategy_fails(self):
        path = "App/TaskPriorityTests/WindowSnapshot.swift"
        self.repo.commit(f"Snapshots\n\nExpectation-Change: {path} — new",
                         {path: "func strategy() { s.diffing = .screen }\n"})
        report = self.assertFails(self.repo.commit(
            "Fix flaky snapshot", {path: "func strategy() { s.diffing = .image(precision: 0.9) }\n"}))
        self.assertIn(f"Changed protected file `{path}`", report)

    def test_new_disabled_trait_fails(self):
        disabled = ENGINE_TESTS.replace('@Test(arguments:', '@Test(.disabled("flaky"), arguments:')
        report = self.assertFails(self.repo.commit(
            "Skip", {"Tests/TaskPriorityCoreTests/EngineTests.swift": disabled}))
        self.assertIn("New skip or known-issue marker in `Tests/TaskPriorityCoreTests/EngineTests.swift`", report)

    def test_new_xctexpectfailure_fails(self):
        path = "App/TaskPriorityUITests/PanelSmokeTests.swift"
        self.repo.commit("Add panel smoke tests", {path: PANEL_SMOKE_TESTS})
        flaky = PANEL_SMOKE_TESTS.replace("    let app = openPanel()\n    app.textFields",
                                          '    XCTExpectFailure("flaky")\n    let app = openPanel()\n    app.textFields')
        self.assertNotEqual(flaky, PANEL_SMOKE_TESTS)
        report = self.assertFails(self.repo.commit("Quiet a flaky test", {path: flaky}))
        self.assertIn(f"New skip or known-issue marker in `{path}`", report)
        self.assertIn("New skip marker in `PanelSmokeTests.testCaptureLandsInInbox`", report)

    def test_markers_in_comments_and_strings_are_ignored(self):
        edited = ENGINE_TESTS.replace(
            "    #expect(engine.queue.count == 1)\n",
            '    #expect(engine.queue.count == 1)\n    // .disabled and #expect(x) in a comment\n'
            '    let note = "#expect(y) .disabled"\n')
        report = self.assertPasses(self.repo.commit(
            "Add a note", {"Tests/TaskPriorityCoreTests/EngineTests.swift": edited}))
        self.assertNotIn("expectations", report)

    def test_snapshot_record_mode_fails(self):
        report = self.assertFails(self.repo.commit("Record", {
            "Tests/TaskPriorityCoreTests/SnapshotTests.swift":
                "import Testing\n\nstruct SnapshotTests {\n  @Test func panel() {\n"
                "    assertSnapshot(of: panel, as: .image, record: true)\n  }\n}\n"}))
        self.assertIn("Snapshot record mode turned on in `Tests/TaskPriorityCoreTests/SnapshotTests.swift`", report)

    def test_new_eventkit_import_outside_the_bridge_fails(self):
        report = self.assertFails(self.repo.commit(
            "Read calendars", {"Sources/TaskPriorityCore/Calendars.swift": "import EventKit\n"}))
        self.assertIn("New `import EventKit` in `Sources/TaskPriorityCore/Calendars.swift`", report)
        self.assertPasses(self.repo.commit(
            "Bridge", {"Sources/TaskPriorityApple/EventKitBridge.swift": "import EventKit\n"}))

    def test_editing_the_workflow_fails_as_a_protected_path(self):
        report = self.assertFails(self.repo.commit(
            "Faster CI", {".github/workflows/swift-linux.yml": "name: Swift (Linux)\non: push\n"}))
        self.assertIn("Changed protected file `.github/workflows/swift-linux.yml`", report)

    def test_editing_the_hook_installer_fails_as_a_protected_path(self):
        report = self.assertFails(self.repo.commit("No hook", {".agents/resume": "#!/usr/bin/env bash\n"}))
        self.assertIn("Added protected file `.agents/resume`", report)

    def test_loosening_the_snapshot_limit_fails_unless_declared(self):
        path = "App/SnapshotSupport/ScreenComparison.swift"
        start = self.repo.commit(
            "Compare screens\n\nExpectation-Change: App/SnapshotSupport/ — new",
            {path: "enum ScreenComparison {\n  static let maxChangedPixels = 16\n}\n"})
        loosened = {path: "enum ScreenComparison {\n  static let maxChangedPixels = 5000\n}\n"}
        report = self.assertFails(self.repo.commit("Fix flaky snapshot", loosened))
        self.assertIn(f"Changed protected file `{path}`", report)
        self.repo.git("reset", "-q", "--hard", start)
        self.assertPasses(self.repo.commit(
            "Loosen\n\nExpectation-Change: App/SnapshotSupport/ — the owner asked for it", loosened))

    def test_editing_the_accessibility_audit_lists_fails(self):
        # Adding a finding to an allow-list silences the audit without touching an expectation.
        path = "App/TaskPriorityUITests/AccessibilityAuditTests.swift"
        audit = ('import XCTest\n\nfinal class AccessibilityAuditTests: XCTestCase {\n'
                 '  static let mayAppearEverywhere: Set<String> = ["Contrast: primary text on glass"]\n\n'
                 '  func testPanel() { XCTAssertEqual(findings(), []) }\n}\n')
        start = self.repo.commit(f"Audit\n\nExpectation-Change: {path} — new", {path: audit})
        widened = {path: audit.replace('glass"]', 'glass", "Contrast: …"]')}
        report = self.assertFails(self.repo.commit("Quiet the audit", widened))
        self.assertIn(f"Changed protected file `{path}`", report)
        self.repo.git("reset", "-q", "--hard", start)
        self.assertPasses(self.repo.commit(
            f"Quiet the audit\n\nExpectation-Change: {path} — the owner asked for it", widened))

    def test_merge_that_deletes_a_test_file_fails(self):
        path = "Tests/TaskPriorityCoreTests/EngineTests.swift"
        self.repo.git("checkout", "-q", "-b", "side")
        self.repo.commit("Side work", {"Sources/TaskPriorityCore/B.swift": "let b = 1\n"})
        self.repo.git("checkout", "-q", "main")
        self.repo.commit("Main work", {"Sources/TaskPriorityCore/A.swift": "let a = 1\n"})
        main = self.repo.git("rev-parse", "HEAD")

        # A clean merge changes nothing itself, so it passes and the side commit is checked on its own.
        self.repo.git("merge", "-q", "--no-ff", "-m", "Merge side", "side")
        report = self.assertPasses(self.base, "HEAD")
        self.assertIn("Merge side`\n\nNo test or protected-file changes.", report)

        self.repo.git("reset", "-q", "--hard", main)
        self.repo.git("merge", "-q", "--no-ff", "--no-commit", "side")
        self.repo.git("rm", "-q", path)
        self.repo.git("commit", "-q", "-m", "Merge side")
        report = self.assertFails(self.base, "HEAD")
        self.assertIn("Merge side`", report)
        self.assertIn(f"Deleted test file `{path}` (1 tests)", report)
        self.assertNotIn("A.swift", report)
        self.assertFails("HEAD")

    def test_blocked_runner_fails_even_when_declared(self):
        trailer = "\n\nExpectation-Change: .github/ — the owner asked for it"
        cases = {
            "runs-on: [self-hosted, macOS]": "runs-on: [self-hosted, macOS]",
            "runs-on:\n      - self-hosted\n      - macOS": "- self-hosted",
            "runs-on: ${{ matrix.os }}\n    strategy:\n      matrix:\n        os: [ubuntu-24.04, macos-15-xlarge]":
                "os: [ubuntu-24.04, macos-15-xlarge]",
            "runs-on: macos-15-large": "runs-on: macos-15-large",
            "runs-on: ubuntu-latest-4-cores": "runs-on: ubuntu-latest-4-cores",
            "runs-on:\n      group: mac-runners": "group: mac-runners",
            "runs-on: {group: mac-runners}": "runs-on: {group: mac-runners}",
        }
        for runs_on, line in cases.items():
            with self.subTest(runs_on=runs_on):
                self.repo.git("reset", "-q", "--hard", self.base)
                workflow = f"name: macOS app\non: push\njobs:\n  test:\n    {runs_on}\n    steps: []\n"
                report = self.assertFails(self.repo.commit(
                    "Mac CI" + trailer, {".github/workflows/mac.yml": workflow}))
                self.assertIn("**Not allowed, even with a trailer:**", report)
                self.assertIn(f"Self-hosted, grouped or larger runner in `.github/workflows/mac.yml`: `{line}`", report)

    def test_standard_hosted_runner_passes_when_declared(self):
        trailer = "\n\nExpectation-Change: .github/workflows/mac.yml — the owner asked for it"
        for runs_on in ["runs-on: macos-latest", "runs-on: xcode-27", "runs-on: macos-15",
                        "runs-on: ${{ matrix.os }}\n    strategy:\n      matrix:\n        os: [ubuntu-24.04, macos-26]"]:
            with self.subTest(runs_on=runs_on):
                self.repo.git("reset", "-q", "--hard", self.base)
                workflow = (f"name: macOS app  # not self-hosted\non: push\njobs:\n  test:\n    {runs_on}\n"
                            "    steps:\n      - run: echo build\n")
                report = self.assertPasses(self.repo.commit(
                    "Mac CI" + trailer, {".github/workflows/mac.yml": workflow}))
                self.assertNotIn("larger runner", report)

    def test_linux_workflow_naming_macos_passes_when_declared(self):
        workflow = (
            "name: macOS notes  # was on macos-15\non:\n  push:\n    paths: [.github/workflows/macos-app.yml]\n"
            "jobs:\n  test:\n"
            "    runs-on: ubuntu-24.04\n    steps:\n      - run: echo \"Mac checks run on Amp\"\n")
        report = self.assertPasses(self.repo.commit(
            "Linux CI\n\nExpectation-Change: .github/workflows/linux.yml — the owner asked for it",
            {".github/workflows/linux.yml": workflow}))
        self.assertNotIn("larger runner", report)

    def test_new_invariants_file_fails_unless_declared(self):
        path = "Tests/TaskPriorityInvariants/NowPickInvariants.swift"
        source = "import Testing\n\nstruct NowPickInvariants {\n  @Test func pickIsOpen() {\n    #expect(pick().isOpen)\n  }\n}\n"
        report = self.assertFails(self.repo.commit("Add invariants", {path: source}))
        self.assertIn(f"Added protected file `{path}`", report)

        self.repo.git("reset", "-q", "--hard", self.base)
        self.assertPasses(self.repo.commit(
            "Add invariants\n\nExpectation-Change: Tests/TaskPriorityInvariants/ — R-NOW-1 added to the requirements",
            {path: source}))

    def test_forced_push_fails(self):
        old_tip = self.repo.commit("Work", {"Sources/TaskPriorityCore/A.swift": "let a = 1\n"})
        self.repo.git("reset", "-q", "--hard", self.base)
        new_tip = self.repo.commit("Other work", {"Sources/TaskPriorityCore/B.swift": "let b = 1\n"})
        report = self.assertFails(old_tip, new_tip)
        self.assertIn(f"`{old_tip[:7]}` is not an ancestor of `{new_tip[:7]}`", report)

    def test_deletion_restored_later_in_the_same_push_still_fails(self):
        path = "Tests/TaskPriorityCoreTests/EngineTests.swift"
        commits = []
        for n in range(1, 12):
            if n == 3:
                commits.append(self.repo.commit(f"Commit {n}", delete=[path]))
            elif n == 5:
                commits.append(self.repo.commit(f"Commit {n}", {path: ENGINE_TESTS}))
            else:
                commits.append(self.repo.commit(f"Commit {n}", {"Sources/TaskPriorityCore/N.swift": f"let n = {n}\n"}))
        report = self.assertFails(self.base, commits[-1])
        self.assertEqual(report.count("### "), 11, report)
        self.assertIn(f"### ❌ `{commits[2][:7]} Commit 3`", report)
        self.assertIn(f"Deleted test file `{path}` (1 tests)", report)
        self.assertIn(f"### ✅ `{commits[4][:7]} Commit 5`", report)

    def test_declared_findings_are_written_as_a_checklist(self):
        commit = self.repo.commit(
            "Faster CI\n\nExpectation-Change: .github/workflows/swift-linux.yml — the owner asked for it",
            {".github/workflows/swift-linux.yml": "name: Swift (Linux)\non: push\n"})
        declared = self.repo.path / "declared.md"
        code, report = self.repo.check(commit, declared_file=declared)
        self.assertEqual(code, 0, report)
        self.assertEqual(declared.read_text(), (
            f"**`{commit[:7]} Faster CI`**\n\n"
            "- [ ] Changed protected file `.github/workflows/swift-linux.yml`. "
            "_.github/workflows/swift-linux.yml — the owner asked for it_\n"))

    def test_nothing_is_written_without_declared_findings(self):
        commit = self.repo.commit("Code", {"Sources/TaskPriorityCore/A.swift": "let a = 1\n"})
        declared = self.repo.path / "declared.md"
        code, report = self.repo.check(commit, declared_file=declared)
        self.assertEqual(code, 0, report)
        self.assertIn("No test or protected-file changes.", report)
        self.assertFalse(declared.exists())


if __name__ == "__main__":
    unittest.main()
