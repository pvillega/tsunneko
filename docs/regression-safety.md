# Regression safety: decisions and history

Between 11 and 23 December 2026 the "Stabilise app" work added checks that stop agents from quietly breaking tests or screens. This page records what shipped and where it lives in the repository. It also links the Amp documents that hold the research and proposals behind it.

**The code and AGENTS.md describe current behaviour.** The Amp documents below are historical. Several still read as drafts or describe options that were later dropped, so check this page before acting on one of them.

## What shipped

| Protection | Where it lives | Main commits |
| --- | --- | --- |
| Test integrity check on every commit of each push, with `Expectation-Change:` trailers and the "Expectation changes to review" issue | `.github/scripts/test-integrity`, its tests in `.github/scripts/test_test_integrity.py`, the pre-push hook installed by `.agents/resume`, the rules in AGENTS.md | `513b2a0`, `aff7111`, `df0ad12`, `06677b4`, `e5fbf16`, `3f96b57` |
| `main` accepts changes only through pull requests: the GitHub ruleset "Protect main" requires the `integrity` and `test` checks with the branch up to date, and blocks force pushes and deleting `main`, with no bypass. The `integrity-main` job runs the integrity check from `main`'s copy of its workflow and script | GitHub repository settings (Rules); `.github/workflows/integrity-main.yml` | ruleset on 28 Dec 2026 |
| Daily watch that fails when a push to `main` has no passing integrity step | `.github/workflows/test-integrity-daily.yml` (07:00 UTC) | `efe0492` |
| Requirement invariants: 18 rules on generated inputs, each named after its requirement ID | `Tests/TaskPriorityInvariants` and its README | `e297510`, `2bb878b` |
| Weekly mutation run with xcmutate over the engine and store. It fails while any mutant survives | `.github/workflows/mutation-weekly.yml` (Fridays 18:00 UTC), `.github/mutation.sh`, `xcmutate.accepted.json` (78 accepted mutants with reasons) | `7fc3c56`, `e0a84a9`, `eaf1218` |
| App harness: frozen clock (`TP_NOW`) and launch switches (`TP_APPEARANCE`, `TP_PANE`, `TP_OPEN`) | `App/TaskPriority/LaunchOptions.swift`, AGENTS.md "macOS app" | `42bb8d6`, `a6a960c` |
| Window-page snapshots, light and dark, at most 16 changed pixels | `App/TaskPriorityTests`, `App/SnapshotSupport`, baselines in `__Snapshots__` | `939e5f6`, `fd66ff2`, `4368d9c` |
| Panel smoke tests, flow tests and the accessibility audit | `App/TaskPriorityUITests` | `5137a1a` |
| Rules for running the Mac suites and recording baselines on an Amp Mac satellite | AGENTS.md "Running the Mac suites on a satellite" | `18b85aa` |

## Decisions

- **Agents deliver through pull requests under the owner's GitHub credentials (28 Dec 2026).** Before that they pushed straight to `main`, guarded by the integrity check, since the owner chose not to add a second account (test integrity proposal, options A and B). A ruleset now requires the checks instead of an approval, because GitHub never lets a change's author approve it. On a pull request, GitHub runs the branch's copy of `swift-linux.yml`; `integrity-main.yml` runs on `pull_request_target`, which always takes the workflow from `main`, so a branch cannot change that check's verdict on itself.
- **GitHub Actions uses only standard GitHub-hosted runners (30 Dec 2026).** A GitHub macOS job shipped in `22c779b` and was removed in `c7fd87f` because its runners cost too much in the private repository, and from `e5fbf16` the integrity check failed on any macOS runner. Once the repository went public, where standard runners are free, the check instead fails on self-hosted runners, runner groups and larger runners: the first would run fork pull requests' code on the owner's machines, and larger runners are billed even on public repositories. The weekly mutation audit moved off the Miren-fleet `fleet-ci` runner for the same reason. GitHub blocks `pull_request_target` on public repositories by default, so a repository Actions policy allows it for `integrity-main.yml` alone.
- **The menu-bar panel has no image comparisons.** Its Liquid Glass renders blank in the app's process, and real screenshots differ by 80,000 to 100,000 pixels between satellites. The comparisons were dropped in `e74376f`, and flow and audit tests cover the panel instead.
- **Only the owner commits snapshot baselines**, and the comparison limits in `App/SnapshotSupport` are a protected path (`3f96b57`).
- **The dark "Next" button in window snapshots is a limit of the tests, not an app bug.** Snapshot windows are never focused, so glass buttons draw as inactive. Rendering them focused makes those pages blank, so the harness stays as it is.
- **A trailer that cites the owner quotes the owner's words and links the thread** (`fadfa8c`).
- **Mutation testing uses xcmutate, not Muter, once a week, and the run fails the build.** The owner chose a weekly failing run over a per-push report. The backlog of 268 undetected mutants was cleared to 0 survived and 0 unreached, plus the 73 accepted ones.
- **Invariants use PropertyBased.** A trial of the Hegel bindings found nothing PropertyBased missed, at a higher cost. Two requirement questions the invariants raised were settled: un-completing a dropped task's reminder reopens it (Q4, 12 Dec 2026), and a calendar day off wins over a marked half holiday (OPEN-2, 20 Dec 2026). Both are recorded in the requirements document.

## Deferred or dropped

- Deferred: the rule that flags a commit undoing most of a recent commit from another thread, and a coverage ratchet (test integrity proposal, options C and D).
- Dropped: the GitHub macOS CI job, panel image baselines, and in-process snapshots of glass surfaces.
- Not adopted: Bombadil (it tests web and terminal UIs only), Muter, Sentry Snapshots and Antithesis.

## Still open on 23 December 2026

- [Issue #1, "Expectation changes to review"](https://github.com/Miren-fleet/task-priority/issues/1), stays open. The owner's review ticked all 217 items from the first 18 commits; items CI posted after that still wait for review.
- The first scheduled mutation run on GitHub is due on Friday 25 December 2026. No GitHub run had happened yet when this page was written.

## Amp documents

All of these are workspace-visible Amp documents. Read them with Amp's artifact tool or in a browser.

| Document | What it holds | State |
| --- | --- | --- |
| [Regression safety research](https://ampcode.com/artifacts/regression-safety-research-9686424f-17a7-4815-a3da-a56838b0d1b6) | The starting research: options compared, the Bombadil and Hegel assessments, and the build order | Historical. Written before anything was built; it calls the repository private and user-owned, which is no longer true |
| [Regression safety review](https://ampcode.com/artifacts/regression-safety-review-e7c9faee-0238-4a24-a214-5658955dd7f3) | Independent review of the four workstreams and what each would miss | Historical. Its findings fed the shipped work above |
| [Test integrity proposal](https://ampcode.com/artifacts/test-integrity-proposal-6e770983-81b1-45c8-8caf-b4c11bc2440f) | Design of the integrity check, approval options A to D, and its replay over the history | Shipped as direct push; options C and D and the undo rule are deferred. AGENTS.md has the current rules |
| [Requirement invariants proposal](https://ampcode.com/artifacts/requirement-invariants-proposal-bb88e47b-cd29-4c63-9157-cdf06970ac00) | The 19 rules, the injected-regression spike, and the PropertyBased versus Hegel comparison | All rules built |
| [Mutation testing trial](https://ampcode.com/artifacts/mutation-testing-trial-e1db174a-0195-468a-b6e7-79493a237c1c) | xcmutate and Muter trials, costs, and the weekly-run design | Shipped. Its last section says the workflow "waits to be pushed" and lists the 268-mutant backlog; both are out of date |
| [App testing proposal](https://ampcode.com/artifacts/app-testing-proposal-2f48168e-4018-4156-a7b5-0344320749d2) | Satellite experiments, harness seams, snapshot and UI-test stages | Stages 1 to 3 shipped; the macOS CI job and panel baselines were dropped. Marked Draft |
| [Issue 1 open decisions](https://ampcode.com/artifacts/issue-1-open-decisions-a4040cff-48b3-4d43-87ad-b7f2f7e06c1c) | The owner's six choices on the first 18 commits of issue #1, and why the dark "Next" button needs no fix | Applied |
| [checking-window-snapshots](https://ampcode.com/artifacts/skills/checking-window-snapshots-bb72586d-e62c-40e3-8858-d333ecb4d3cf) | Skill for checking and re-recording window snapshots on a satellite | Current, and consistent with AGENTS.md "Screen snapshots" |

The work ran in the [Stabilise app Space](https://ampcode.com/threads/T-01a26646-01a2-76a5-b8e6-3c7fe0dc06cd) and its child threads; each commit's `Amp-Thread-ID` trailer names the thread that made it.
