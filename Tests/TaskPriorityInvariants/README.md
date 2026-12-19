# Requirement invariants

Each test here checks one rule from the requirements document (linked from `docs/requirements.md`) on generated inputs, with [PropertyBased](https://github.com/x-sheep/swift-property-based). The example tests elsewhere check chosen cases; these check that a rule holds for every case the generators reach, and they stay apart from those tests so that changing an example test does not change a rule.

| ID | Requirement | Rule |
| --- | --- | --- |
| NOW-2 | C3, Q7 as changed 10 Dec 2026 | A commitment takes over from leave-by (start minus travel) until it ends, never earlier |
| STORE-1 | Q4, C25 | No task row is ever hard-deleted, over any sequence of actions and syncs |
| STORE-3 | Q9 | Sync never soft-deletes a row; a reminder missing from Reminders flags its open row as orphaned |
| REC-1 | Repeat rules (section 4), `9aecd1b` | Every rule EventKit can build round-trips through snapshot RRULE text |

The full proposal, with the rules still to add, is the Amp document "Requirement invariants proposal".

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
