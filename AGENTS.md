# Tsunneko (formerly task-priority)

A macOS app (and possibly an iOS app) for GTD-style load management, synced to Calendar and Reminders. It is meant to run on the owner's own devices: no App Store distribution and no subscription.

## Toolchain

- Swift version is pinned in `.swift-version`. `.agents/setup` installs that toolchain on Linux orbs with swiftly, so `swift build`, `swift test`, and `swift format` work there.
- Keep platform-independent logic (prioritization, scheduling rules, models) in a Swift package with no Apple-only imports, so its tests run on the Linux orb without a Mac.
- Code that uses EventKit, SwiftUI, AppKit, or UIKit only builds on macOS. Build and test it, and use the iOS Simulator, on a Mac satellite (`mac_sidecar` start, then `xcodebuild` in `mac_shell`).
- Every macOS build and check runs on an Amp Mac satellite, never on GitHub Actions. GitHub's macOS runners cost too much: never add a workflow with a macOS `runs-on` (such as `macos-*` or `xcode-*`), and never re-enable or dispatch the disabled "macOS app" workflow. GitHub Actions runs Linux jobs only. Keep each Mac satellite up for as little time as possible: start it only when the change needs macOS, batch the builds and tests into as few runs as you can, and `mac_sidecar` stop it as soon as you have the results.
- Installing on the owner's iPhone uses a free Apple ID (Personal Team) from Xcode on a real Mac. Those builds expire after 7 days and cannot use TestFlight, which needs a paid developer account.

## Test integrity check

- CI runs `.github/scripts/test-integrity` on every commit of each push and pull request. It fails when a commit deletes a test file, removes or renames a test, changes a `@Test(arguments:)` list, lowers a test's `#expect`/`#require` count, adds a skip or known-issue marker or a snapshot record mode, removes a test target, touches a protected path (`.github/`, `.agents/setup`, `.swift-version`, `Tests/TaskPriorityInvariants*`, `xcmutate.accepted.json`, snapshot baselines), or adds `import EventKit` outside the bridge files listed below. It also fails when a workflow under `.github/workflows/` runs a job on a macOS runner, and no trailer clears that. It lists every removed or added expectation in the job summary.
- Never remove, rename or weaken tests to make CI pass. A test that fails after your change means the change is wrong until shown otherwise.
- Before every push, run `.github/scripts/test-integrity origin/main HEAD` and `git diff --stat origin/main..HEAD`. If either shows tests or files you didn't mean to touch, stop and investigate; never push past it. The pre-push hook that `.agents/setup` installs runs the same check on the commits being pushed; never bypass it with `--no-verify`.
- CI posts declared changes to the open "Expectation changes to review" issue for the owner. A daily check outside the repository re-runs the script from a pinned commit over everything pushed to `main` and tells the owner when a push has no passing "Test integrity" run, so removing or editing the CI step does not hide a change.
- The script's own tests are in `.github/scripts/test_test_integrity.py`, which builds small throwaway git repositories and runs the script on them; CI runs it in the "Swift (Linux)" workflow. After changing the script, run `python3 .github/scripts/test_test_integrity.py` and add a case there for the rule you changed.
- When a change to tests or protected files is intended, add one trailer per item to the commit message, naming the test, suite, file or path and why: `Expectation-Change: RecurrenceRuleTests.swift — <requirement ID or reason>`. Use it only when the owner asked for the change or the requirements document changed. The check still reports declared changes for the owner to review.

## Database migrations

- Migrations live in `Sources/TaskPriorityStore/Schema.swift`. Only append a new migration; never rename, reorder, edit or remove one that has been pushed, and add its name to `MigrationTests.shipped`.
- `MigrationTests` upgrades a database file with rows from every earlier version to the latest and checks the data. When a migration adds a table or changes data, seed rows for it in `MigrationTests.seed` and check them after the upgrade.
- Keep migrations to SQL that runs inside a transaction (no `PRAGMA` changes or `VACUUM`), so a failed one rolls back. The store refuses a database migrated by a newer build.

## Requirements

- Requirements, research and decisions live only in the Amp document linked from `docs/requirements.md`. Read it with the artifact tool before planning or implementing features, and update it there rather than copying it into the repo.
- Deferred v2/v3 items are in section 8 of that document. The model comparison harness and results are in `docs/research/model-eval/`.
- `Tests/TaskPriorityInvariants` checks rules from that document on generated inputs, each named after its requirement ID. Change a rule there only when its requirement changes, never to make a failing test pass, and give that commit an `Expectation-Change:` trailer naming the rule and the decision. Its README has the rest, including how to replay a failure.

## macOS app

- The menu-bar app lives in `App/`. Its Xcode project is generated: `brew install xcodegen`, then `xcodegen` in `App/`. Build on a Mac satellite with `xcodebuild -project App/TaskPriority.xcodeproj -scheme TaskPriority CODE_SIGN_IDENTITY=- build`.
- On a Mac satellite, EventKit permission prompts can be accepted with UI scripting: `osascript -e 'tell application "System Events" to tell process "UserNotificationCenter" to click button "Allow" of window 1'` (the Calendar prompt's button is "Allow Full Access"). Use fake data only.
- Ad-hoc signed builds lose Calendar/Reminders permission on every rebuild. On the owner's Mac, sign with the Personal Team.
- Screens that do the same job must look and work the same. When the same data is edited in more than one place (for example in onboarding and in Settings), build one shared view and use it everywhere instead of a second copy; `AreasEditor` and `ListRolesEditor` are the examples. Before changing such a screen, search for the other places that show or edit the same data and change them together. The same goes for smaller pieces: one action has one label everywhere ("Done", "Drop", "Skip", "Swap to this project"), menus and pickers that offer the same options list them in the same order, and existing shared pieces are reused rather than rebuilt: `NumberField` for every number entry, `displayNames` for naming Reminders lists and calendars, `SpecialLists.keys` for list-role names and order, `MissedRow` for missed tasks, and `AppModel.ritualKinds` with `ritualTitles` for rituals.
- Debug builds default to `~/Library/Application Support/TaskPriority-Fake/fake-data.json` (`FakeBridge`, sample in `FakeData+Sample.swift`). The Debug bundle id is `dev.pvillega.taskpriority.debug`, so preferences and permissions stay apart from Release. `TP_REAL_DATA=1` opts a Debug build into real data; `TP_FAKE_DATA=1` puts any build on fake data. Preferences go through `UserDefaults.app`, never `UserDefaults.standard`: on fake data they live in a separate `<bundle id>.fake` suite, one per `TP_DATA_DIR` when that is set.
- The app reads the time from `AppClock.now`, never `Date()`, and `TimelineView` contents use `context.now`, not `context.date`. On fake data, `TP_NOW=2026-12-09T10:00:00+01:00` freezes that clock, seeds the guide's line choice and treats Codex and Apple's on-device model as missing, and a fresh `TP_DATA_DIR` builds the sample data around it, so the app shows the same state at any hour. A UI test moves that frozen clock on, to reach a time limit within one launch, by posting `AppClock.advanceNotification` (`Flow.advanceClock(minutes:)`). Also on fake data only, `TP_APPEARANCE=dark|light` sets the app's appearance (the panel included; `-AppleInterfaceStyle` does not), `TP_PANE=now|today|inbox` picks the panel's first pane, and `TP_OPEN` opens a window at launch, such as `main:board`, `settings:lists`, `onboarding:apply`, `ritual:weeklyReview` or `help:glossary`; `LaunchOptions.swift` lists every value.
- UI smoke tests are in `App/TaskPriorityUITests` and run on a Mac satellite with `xcodebuild -project App/TaskPriority.xcodeproj -scheme TaskPriority CODE_SIGN_IDENTITY=- test`. XCUITest sees the menu-bar panel as a dialog (`app.dialogs`), opened by clicking `app.statusItems.firstMatch`. Give icon-only buttons a `Label` so VoiceOver and the tests read a name. `FlowTests` drive the panel's main flows and relaunch on the same data folder to catch lost writes. `AccessibilityAuditTests` run `performAccessibilityAudit()` on the panel and list the findings that remain by name, per state; fix a new finding rather than listing it, and remove an entry once its finding is gone.
- Keep EventKit objects inside `EventKitBridge.swift`, its extensions `Restore.swift` and `FakeData+EventKit.swift`, and its helper `TravelTime.swift`. Add shared operations to `RemindersBridge` and both implementations. Fake mode never requests live routes. Its only access to real data is the read-only `EventKitBridge.copyOfRealData()` import after explicit confirmation in Settings.

## Screen snapshots

- Two suites compare screens with baselines under `__Snapshots__`, light and dark, on fake data at `TP_NOW` with the sample set up as onboarding would (`AppModel.setUpSample()`; `TP_SETUP=sample` does it at launch). `App/TaskPriorityTests` renders the window pages in the app's process. The menu-bar panel is Liquid Glass, which renders blank there, so `PanelSnapshotTests` in `App/TaskPriorityUITests` compares real screenshots. Both use `ScreenComparison` (`App/SnapshotSupport`): at most 16 changed pixels, so a missing icon fails.
- Baselines belong to the machine image that records them (glass takes its tint from the wallpaper), and only the owner commits them. Never commit `__Snapshots__` files. No CI job compares or records snapshots; they run only on a Mac satellite. Recording uses `SNAPSHOT_TESTING_RECORD=all` and then `App/Scripts/extract-panel-baselines`, because the sandboxed UI test runner attaches panel screenshots to the result bundle instead of writing them; comparing uses `SNAPSHOT_TESTING_RECORD=never`.
- To try a change on a Mac satellite, record and compare there, then delete the satellite's baselines: `TEST_RUNNER_SNAPSHOT_TESTING_RECORD=all xcodebuild … -resultBundlePath /tmp/rec.xcresult test`, `App/Scripts/extract-panel-baselines /tmp/rec.xcresult`, then the same test command with `never`. A screen that differs between two runs on the same machine is a bug in the test or the app; fix it rather than raise the limit.

## Help

- The app's Help window (the question-mark menu at the bottom of the menu-bar window) has a newcomer tutorial, a guide per screen and a glossary. Its text is in `App/TaskPriority/HelpContent.swift`; `HelpView.swift` only lays it out.
- The help describes what the app does now, never what is planned. Any change that adds, renames, moves or removes a screen, button, menu item, setting or keyboard shortcut, or changes a rule the help explains (how Now picks, takeover timing, starvation, capture grammar, what is written to Reminders, ritual expiry, limits), updates the matching text in `HelpContent.swift` in the same commit. Search it for the old label before renaming a control. Add a glossary entry for a new concept the owner meets in the UI.
- Keep the wording plain and the labels identical to the UI (same capitalization, same ellipsis), and say "not editable in the app yet" for things the engine uses but no screen sets.

## Guide mascots

- Mascot art, the painting prompt templates and the Blender rig live in `design/mascot/`. Before making a new guide, an expression or an outfit, read `design/mascot/README.md` and follow its steps: paint from `reference/cat.png` with the templates, keep the shared rules (proportions, collar tag, frame, six moods), and inspect every image before keeping it.

## Localization

- The app is English only; translation is a v2 item (requirements document, section 8). Keep new code ready for it: put user-facing text in string literals passed to `Text`, `Button`, `Label`, `Toggle` and the like, or in `LocalizedStringKey` / `String(localized:)`, never built from `String` variables or concatenation; use interpolation inside the literal for values (`Text("\(count) items")`), and format dates, times and numbers with `formatted()` so they follow the locale. Weekday names come from `Calendar` symbols, not hard-coded English.
- Text that must stay English is the capture grammar's keywords (`today`, `due`, weekday names in `Capture.swift`) and the MCP tool descriptions.
