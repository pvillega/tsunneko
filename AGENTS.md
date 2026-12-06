# task-priority

A macOS app (and possibly an iOS app) for GTD-style load management, synced to Calendar and Reminders. It is meant to run on the owner's own devices: no App Store distribution and no subscription.

## Toolchain

- Swift version is pinned in `.swift-version`. `.agents/setup` installs that toolchain on Linux orbs with swiftly, so `swift build`, `swift test`, and `swift format` work there.
- Keep platform-independent logic (prioritization, scheduling rules, models) in a Swift package with no Apple-only imports, so its tests run on the Linux orb without a Mac.
- Code that uses EventKit, SwiftUI, AppKit, or UIKit only builds on macOS. Build and test it, and use the iOS Simulator, on a Mac satellite (`mac_sidecar` start, then `xcodebuild` in `mac_shell`).
- Installing on the owner's iPhone uses a free Apple ID (Personal Team) from Xcode on a real Mac. Those builds expire after 7 days and cannot use TestFlight, which needs a paid developer account.

## Requirements

- Requirements, research and decisions live only in the Amp document linked from `docs/requirements.md`. Read it with the artifact tool before planning or implementing features, and update it there rather than copying it into the repo.
- Deferred v2/v3 items are in section 8 of that document. The model comparison harness and results are in `docs/research/model-eval/`.
