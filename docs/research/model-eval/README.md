# Model comparison: estimates and inbox de-duplication

Run on 5 Dec 2026 on the owner's M5 Pro (macOS 27.2, codex-cli 0.174.0, Claude Code 2.1.337). Results and conclusions are in the requirements document linked from [`docs/requirements.md`](../../requirements.md), section 4 ("Model comparison").

- `tasks.json`: 40 synthetic tasks. `dup_group` is the ground truth for duplicates (same letter = duplicates); `prior` is a plausible minutes band written before any model answered (a judgment, not ground truth).
- `AFMEval.swift`: Apple on-device model (Foundation Models + `NLEmbedding`). Needs a real Apple Intelligence Mac; virtual Macs report `deviceNotEligible`.
  `swiftc -parse-as-library -O AFMEval.swift -o afm-eval && ./afm-eval tasks.json > afm.json`
- `run-cloud-models.sh`: Sol and Terra through `codex exec`, Opus and Sonnet through `claude -p`, using existing logins. Writes `out/`.
- `afm.json`, `out/*.json`, `cloud-timings.log`: the December 2026 results.
- `same-day.json`: onboarding's same-day propagation. 32 pairs of all-day entries on the same day in different calendars (16 the same occasion, often in Spanish; 16 not, such as a holiday and a birthday). Run with the app's own matcher on an Apple Intelligence Mac:
  `swift run -c release tp-eval docs/research/model-eval/same-day.json apple-same-day`
  It passes (exit 0) with no false positives and at least 13 of 16 found. Only then turn the propagation on: `defaults write dev.pvillega.taskpriority onboarding.sameDayPropagation -bool true`.

Re-run when Apple ships a new on-device model, or before enabling the v2 "Apple models only" mode.
