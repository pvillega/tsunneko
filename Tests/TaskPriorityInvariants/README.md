# Requirement invariants

Each test here checks one rule from the requirements document (linked from `docs/requirements.md`) on generated inputs, with [PropertyBased](https://github.com/x-sheep/swift-property-based). The example tests elsewhere check chosen cases; these check that a rule holds for every case the generators reach, and they stay apart from those tests so that changing an example test does not change a rule.

| ID | Requirement | Rule |
| --- | --- | --- |
| NOW-1 | C2 | Now shows nothing only when no task can be done and no appointment is due |
| NOW-2 | C3, Q7 as changed 10 Dec 2026 | A commitment takes over from leave-by (start minus travel) until it ends, never earlier |
| NOW-4 | R4-Q1 | An appointment takes over at its time for its likely estimate (30 min default); a cue never does |
| NOW-5 | C5, C9, R4-Q1, R2-Q6 | The picked task can be done now: a next action, not deferred, snoozed or in the future, its project active and open, and no work on a day off |
| NOW-6 | C4 | A plan-order pick comes from the tier the hour favours when that tier has a doable task |
| NOW-7 | Q11 | The Waiting line never names the pick's project |
| NOW-8 | C6, Q11 | More work on a project, in minutes or by working it now, never makes it starving |
| TODAY-1 | C10, R2-Q4 | Today lists at most 3 tasks per project, each in its own project's group and doable at some point today, and has a group for whatever Now picks |
| TIME-1 | One countdown rule, 10 Dec 2026 | The countdown runs to the next commitment's leave-by (start minus travel), in whole minutes rounded up; the heads-up shows in the 10 minutes before |
| CAP-1 | Q14, R2-Q6 | Capacity is amber above 85% and red above 100%; marking a holiday never adds capacity, and a day off in Calendar wins over a marked half holiday (OPEN-2) |
| STORE-1 | Q4, C25 | No task row is ever hard-deleted, over any sequence of actions and syncs |
| STORE-2 | C20, Q2 | Capture writes nothing to Reminders |
| STORE-3 | Q9 | Sync never soft-deletes a row; a reminder missing from Reminders flags its open row as orphaned |
| STORE-4 | Q9 | A second sync with unchanged Reminders changes nothing |
| STORE-5 | C25, Q4 as decided 12 Dec 2026 | The app's Done and Drop complete the reminder at once; after a sync, done and dropped agree with the reminder, so un-completing it reopens the task |
| STORE-6 | C21, plan section 6 | No reminder is created in, or moved into, one of the owner's own lists |
| REC-1 | Repeat rules (section 4), `9aecd1b` | Every rule EventKit can build round-trips through snapshot RRULE text |
| CAPTURE-1 | R3-Q4 | A pasted list gives one item per line, and no word vanishes except leading bullets and the grammar words `due` and `at` |

The full proposal is the Amp document [Requirement invariants proposal](https://ampcode.com/artifacts/requirement-invariants-proposal-bb88e47b-cd29-4c63-9157-cdf06970ac00); all of its rules are built. [`docs/regression-safety.md`](../../docs/regression-safety.md) records what shipped from it and the related decisions.

## Rules for changing this target

- **Change a rule only when its requirement changes.** Never edit a rule, an oracle or a generator to make a failing test pass; fix the code, or ask the owner whether the requirement changed.
- A commit that changes a rule's oracle, check or generator carries an `Expectation-Change:` trailer naming the rule and the decision it follows, such as `Expectation-Change: NOW-2 — Q7 changed 10 Dec 2026`, and updates the rule's test name and the table above. The test integrity check treats this target as protected and fails a change without one.
- Oracles in `Oracles.swift` are written from the requirement text. Do not call engine helpers from them, and do not add `@testable import`.
- Inputs describe themselves from their raw fields, never from values the code under test computes.
- Each property records which states its inputs reached and fails below a floor. If a generator change makes a floor fail, fix the generator, not the floor.
- Leaving a case out of a rule while its requirement is undecided needs an `OPEN-n` name that links the open question, and must be as narrow as that question.

## When a rule fails

The failure prints the shrunk input and a line such as ``Add `.fixedSeed("…")` to the Test to reproduce this issue.`` Add that trait after the test's display name, as in `@Test("NOW-2 · …", .fixedSeed("…"))`, to replay it while you fix the bug. The seed replays only with the same generators and the same PropertyBased version, so once the bug is fixed, remove the trait and add the shrunk input as an ordinary example test in the matching test target (such as `EngineTests` or `ReconcileTests`), named after the rule, so it outlives library and generator changes.

Inputs are random on each run, so a failure can first show up on an unrelated push. Treat it as a real bug found late.

Properties call `checkRule` (`Seeds.swift`) rather than `propertyCheck`. With `TP_PROPERTY_SEED` set to a number, as `.github/mutation.sh` does, every property draws the same inputs on every run, so a mutant counts as killed only by a failure that repeats. Such a failure prints the input as drawn, without shrinking; run the tests with the same `TP_PROPERTY_SEED` to replay it.
