# task-priority: requirements and research

Status: Draft, rounds 1 to 4 of requirements grilling decided (6 Dec 2026). Owner: pvillega.

Master copy (may be newer): https://ampcode.com/artifacts/task-priority-requirements-draft-and-research-03d71ed1-a9fd-4dcf-990c-9867f239c661
Discussion thread: https://ampcode.com/threads/T-01a24797-0188-7170-8cc7-76be235326cf
Model comparison files: [`docs/research/model-eval/`](research/model-eval/)

**Looking for v2 items? See section 8.**

Labels used: **Confirmed** (the owner asked for or decided it), **Proposed** (a recommendation), **Verified** (checked against a primary source), **Unverified** (needs a spike on a Mac).

No implementation, migration or change to personal Calendar or Reminders data was authorized when this was written.

## 1. Confirmed requirements

### Purpose and core behaviour

- **C1 GTD.** The app helps the user focus by deciding what to do next. It follows the main GTD principles: projects and areas of responsibility, an inbox, and flows for capture, clarify, organize and review.
- **C2 Now view.** The main view shows exactly ONE task, "do this next".
- **C3 Calendar exception.** A calendar commitment takes over the Now view. It triggers when the commitment starts, or earlier by its travel time. Rules in Q7.
- **C4 Work hours.** During work hours, work ranks above non-work. Outside work hours, work ranks below other items. Work items are not hidden.
- **C5 Project availability windows.** A project can be actionable only in a weekly recurring window or a finite date interval. Windows are stored in SQLite.
- **C6 Project priority.** Every project has a priority. Lower-priority projects must not starve: the user can see that work is waiting and can swap to it.
- **C7 Visualize the work.** A kanban-style view of projects shows waiting work and where time goes, to support anti-starvation.
- **C8 Defer versus due.** Deferring and due dates are different things. Only calendar items normally carry real due times. Reminders are mostly deferred or undated.
- **C9 Snooze and status.** The pick can be snoozed or have its status changed. Both are recorded in SQLite.

### Views and rituals

- **C10 Today view.** A separate view: today's calendar plus the next N tasks, in order, from each project, to spot work that can run in parallel.
- **C11 Weekly Review.** Triggers automatically on a configured weekday, with a guided wizard.
- **C12 Daily planning and shutdown.** Optional, shown as a skippable banner at the top of the app. If not acted on within X hours, it disappears until the next trigger.
- **C13 Workload limits.** Configurable defaults for active projects, missions and goals, after Newport's Slow Productivity. Warns only; never blocks.
- **C14 Free time is a project.** Free time is a project or area with its own activities.
- **C15 FVP.** Final Version Perfected is used to choose between projects of similar priority and to order tasks for the next week.
- **C16 Capacity.** Planning uses the real hours available per week and task estimates.
- **C17 LLM estimates.** A model estimates each task as a range. v1: Codex, Sol low (R4-Q2).
- **C18 LLM inbox de-duplication.** Apple on-device at capture plus a Codex batch in inbox processing and the Weekly Review (R4-Q3).

### Architecture and data

- **C19 Ownership.**
  - SQLite is the real backend for metadata and tracking: GTD state (inbox, statuses), projects and their priorities and windows, snoozes, estimates, history, and done or skipped marks on calendar occurrences.
  - Reminders is the core store for task entries, so tasks are visible in the Reminders apps and notifications stay native.
  - Calendar is read-only for the app: it **never creates or edits events**.
  - SQLite rows reference Reminders and Calendar items by unique identifier.
- **C20 Entry point.** New entries come in through the app or the MCP server, never through Reminders. Reminders created elsewhere are imported as inbox items (Q2).
- **C21 Lists.** Reminders lists represent areas or projects.
  - One list per active project, plus one "Single actions" list per area.
  - Someday/Maybe and Waiting For are reminders in their own lists, kept in Reminders to ease any future migration. These lists don't count toward limits or capacity.
  - Someday projects: see R2-Q2.
- **C22 Sync.** Sync roughly every few minutes, plus a "Sync now" control.
- **C23 Calendar done and skipped.** Marking a calendar occurrence done or skipped is stored in SQLite and hides the occurrence even while active. Covers birthdays and all-day items.
- **C24 Notifications.** Calendar and Reminders own all notifications. The app has no notification system.
- **C25 Backups.** The app only creates and completes reminders (reversible) and never writes Calendar, so the heavy backup procedure is dropped.
  - An automatic JSON snapshot of every reminder before the first sync and before bulk operations, keeping the last 10.
  - No hard deletes: "drop" completes the reminder and marks it dropped in SQLite.
  - Calendar is never written in v1, including onboarding (R3-Q1).
- **C27 Onboarding, kept simple.**
  - Calendar step (the important one): classify recurring and all-day events (time off or holiday, birthday, busy, info only, ignore). Stored in SQLite only. Calendar has no event-type field, so v1 does not edit or move events.
  - Reminders step: identify existing category lists and map them into the new structure (R2-Q7).
- **C28 Holidays.** Holidays come from Calendar; the Weekly Review can also mark a day as holiday. Holidays reduce capacity.
- **C29 Limit explanations.** Settings explains each default limit and links to its reference (book or blog post).
- **C30 Apple model first.** Apple's on-device model was evaluated first (section 4).
- **C31 More providers.** Later: OpenRouter, Anthropic key, Codex subscription, Grok, Google, Chinese providers by subscription or key where their terms legally allow.
- **C32 v2 iOS app.** Native iOS app with SQLite data synced through iCloud, after v1.
- **C33 Personal scope.** v1 and v2 are for the owner only. New users, distribution and feedback forms are v3.
- **C34 Hardware.** Mac: M5 Pro. The app requires macOS 27 on M3 or later. iPhone: 14 Pro Max (no Apple Intelligence); the v2 iOS app will still require an Apple Intelligence device.
- **C35 Waiting For notes.** Waiting For reminders carry the original project name in their notes.
- **C36 Model comparison.** Done; see section 4.
- **C37 Onboarding test bed.** Test onboarding on a cloud Mac (orb Mac satellite) with fake Reminders and Calendar data.
- **C38 week.fyi behaviours** recorded in section 3; v2 ones in section 8.

### Platforms

- **C26** v1 is the macOS app plus a local MCP server. Mobile capture through OpenAI Dots in v2. Native iOS app later (C32).

## 2. Architecture

| Concern | Owner | Notes |
| --- | --- | --- |
| Task entry: title, notes, done | Reminders | Created and completed by the app or MCP. |
| Inbox, status, project link, defer, snooze, estimates, order, history | SQLite | Keyed by the reminder's identifier. |
| Projects, areas, priorities, windows, limits, capacity | SQLite | Projects are not reminders. |
| Fixed commitments | Calendar (read-only) | Events are never written. |
| Done or skipped calendar occurrences, event classifications | SQLite | Keyed by event identifier plus occurrence start date. |
| Settings | App preferences | |
| Notifications | Reminders and Calendar | Rituals via a "Rituals" reminders list. |

Sync: listen for `EKEventStoreChanged`, full reconcile every 5 minutes and on wake, "Sync now". Items edited or deleted outside the app are flagged orphaned, never silently dropped.

Process model (R2-Q10): the menu-bar app is the only process touching Reminders and SQLite; the MCP binary inside the bundle forwards calls to it locally.

## 3. Research summary

### Evidence (peer-reviewed)

- If-then planning (implementation intentions): d = .27 to .66 across 642 tests (Sheeran et al. 2025). Clarify should produce a concrete next action with a cue.
- A plan for an unfinished goal reduces intrusive thoughts (Masicampo & Baumeister 2011, single lab).
- A "ready-to-resume" note reduces attention residue after switching (Leroy & Glomb 2018).
- Mere urgency effect, replicated 2026: urgent-looking tasks win over more valuable ones. No fake due dates.
- Choice overload evidence is mixed: one task is a sound design but unproven.
- Decision fatigue / ego depletion failed a large replication (Hagger et al. 2016).
- Planning fallacy is robust: estimates need ranges and buffers.
- Time management relates more to wellbeing than performance (Aeon et al. 2021).

### Methodology

- Allen's four criteria (context, time, energy, priority) are the backbone of the selection engine; the calendar is the "hard landscape".
- Weekly Review: get clear, get current, get creative.
- WIP limits (Personal Kanban, Burkeman's *Four Thousand Weeks*, Newport's *Slow Productivity*).
- Forster's Final Version Perfected for ordering.

### Product patterns

- **week.fyi** (10-step tour, Dec 2026, https://week.fyi/?panel=tour):
  - Task kinds: Flexible (rolls to next day), Fixed (that day or never; slips to Missed), Backlog (someday), Weekly (repeats on chosen days).
  - Quick capture with natural language and a preview of what was understood; pasted list becomes one card per line; same box searches. **In v1** (R3-Q4).
  - Morning review of leftovers.
  - Keyword rules auto-applying color, emoji, time. v2.
  - Weather per day and part of day. v2.
  - Calendar events with app-only notes, colors and check-off, never written to the calendar (same model as C23).
  - Day split into morning, noon, afternoon, night, anytime. v2.
  - Manual merge of cards, undo, folding done items.
  - Keyboard-first with jump labels. v2.
- OmniFocus: defer dates, per-project review cadence, forecast view. Sunsama: daily planning and shutdown.

## 4. Integration facts

### Reminders through EventKit (Verified)

- Available: title, notes, url, priority, start and due dates, alarms, recurrence, list, completion.
- Not in EventKit or AppleScript: tags, subtasks, sections, list groups, flags. Workarounds exist (Shortcuts tag actions; private ReminderKit used by `rem`, `remctl` and several MCP servers; reading the Reminders SQLite store with Full Disk Access). v1 uses none of them (Q8).
- Recurring reminders: only the first incomplete occurrence is readable; completing it creates the next. Identifier behaviour unverified (spike 2).

### Calendar (Verified)

- A location chosen from suggestions makes Calendar itself send "time to leave" alerts. The app reads the structured location and can estimate travel with MapKit.
- The Travel Time field is private API only (readable via KVC, as `ekctl` does). Read-only best effort.
- Availability, status and attendee status are public. Events have no done state and no type field.
- Identifiers: `calendarItemIdentifier` is local and can change; occurrence key = identifier + occurrence date (spike 1).

### Codex (Verified)

- `codex exec` runs non-interactively on the ChatGPT sign-in; `-m` model, `-c model_reasoning_effort=...`, `--output-schema` for JSON, `-o` output file.

### Apple Foundation Models (Verified)

- AFM Core (~3B, M1+) and AFM Core Advanced (~20B, macOS 27 on M3+), free per call. AFM Cloud (Private Cloud Compute) has a quota.
- Guided generation (`@Generable`) gives typed output. Weak at reasoning and math per Apple.
- Third-party models (Claude, Gemini, MLX and others) plug in through the `LanguageModel` protocol.
- Apps cannot inherit AI providers the user configured in macOS (the linked ChatGPT account serves Apple's own features only).

### Model comparison (5 Dec 2026, owner's M5 Pro)

40 synthetic tasks, 8 known duplicate groups (one Spanish item), near-misses like the same invoice for another client. Files: [`docs/research/model-eval/`](research/model-eval/).

| | Duplicate groups found | Estimates in plausible band | Time |
|---|---|---|---|
| Apple on-device | 4 of 8, no false matches | 18 of 26; >2× off cloud consensus on 10 of 40 | 26 s for 40 (one call per task) |
| Sol low / medium | 8 of 8, no false matches | 26 / 25 of 26 | 22 s / 21 s (one batch) |
| Terra low / medium | 8 of 8, no false matches | 26 / 25 of 26 | 18 s / 17 s |
| Opus 5.5 | 8 of 8, no false matches | 26 of 26 | 13 s |
| Sonnet 5.5 | 8 of 8, no false matches | 26 of 26 | 8 s |

- Apple squeezes estimates toward 30 to 120 minutes (bill payment 30 vs 5; CI migration 120 vs 960). Its embeddings never offered 3 true pairs as candidates (including the Spanish one) and it rejected 3 more.
- Caveats: one run each; cloud saw all tasks in one call; bands are a judgment; synthetic data.
- Conclusion: cloud for estimates; Apple only as a precise first pass for duplicates.

### MCP (Verified)

- ChatGPT desktop and Codex run local stdio MCP servers from `~/.codex/config.toml`. v1 targets that. Remote access for Dots is v2 (Secure MCP Tunnel or public HTTPS; custom-MCP write access depends on the ChatGPT plan).

## 5. Flows (Proposed)

1. **Capture** (app quick-capture with natural language, or MCP `capture`): inbox row in SQLite; Apple model flags likely duplicates.
2. **Clarify**: GTD questions; project, verb-first next action with a cue, area, rare real deadline, defer-until; timed reminders get kind cue or appointment (R4-Q1); background Codex estimate range, editable; reminder created in its list.
3. **Now view**: constraint filter (calendar exception, appointments, defer/snooze, windows, area rules, time to next commitment), then plan order with starvation guard. Actions: done, snooze, status, swap, resume note.
4. **Today view** (R2-Q4).
5. **Rituals**: daily planning (with "Missed" appointments) and shutdown banners; Weekly Review wizard (inbox to zero with Codex de-dup batch, calendar review, holidays, waiting-for, next actions, FVP ordering, capacity check, someday).
6. **Kanban view**: columns by project with eligible count, last worked, planned vs done hours; starving projects highlighted.

## 6. Decisions

### Round 1

- **Q1** One list per active project plus a single-actions list per area.
- **Q2** Inbox in SQLite only; reminders created outside the app are imported as inbox items.
- **Q3** Someday and Waiting For are reminders in their own lists, excluded from limits.
- **Q4** No hard deletes.
- **Q5** Reminders JSON snapshots, last 10 kept.
- **Q6** The app never edits events. Calendar sends time-to-leave alerts; the app reads locations and estimates travel.
- **Q7** Exception: timed events on chosen calendars, excluding free, cancelled and declined; starts at start − travel − 10 min. All-day events show as a strip with done and skip.
- **Q8** No tags, no private Apple frameworks in v1.
- **Q9** Change notifications, 5-minute reconcile, "Sync now", orphan flags.
- **Q10** Project priority = target share of weekly hours. Availability from calendar plus configured working hours.
- **Q11** Starvation guard: below share or unseen 3 working days gets the next pick; "Waiting" line with Swap.
- **Q12** FVP in the Weekly Review (optional short form daily) sets order; engine applies constraints only.
- **Q13** Estimates as min/likely/max ranges, editable.
- **Q14** Capacity = configured hours − busy calendar time; amber >85%, red >100%.
- **Q15** User confirms every merge.
- **Q16** Defaults: missions/goals ≤2 per area; active projects ≤5 work, ≤4 personal; planned hours ≤100%; today's plan ≤5 tasks. Configurable, explained, with references.
- **Q17** Free time is an area with a protected weekly target.
- **Q18** "Rituals" reminders list for notifications; daily banners expire after 4 h, Weekly Review after 2 days.
- **Q20** MCP tools: capture, Now, Today, complete, snooze, status, list, clarify one item. No bulk or destructive tools.

### Round 2

- **R2-Q1** Personal-only until v3.
- **R2-Q2** "Someday · Projects" list with one placeholder reminder per project; someday actions in "Someday"; activation creates the project list.
- **R2-Q3** One Waiting For list; SQLite holds who, project, follow-up date; project also in notes.
- **R2-Q4** Today view: calendar with done/skip plus each active project's next 3 tasks eligible at any point today, in share order, starving projects marked.
- **R2-Q6** Time-off days zero capacity; holidays markable in the Weekly Review; work excluded on holidays.
- **R2-Q7** Reminders onboarding maps each category list to area, project, Someday or "split later"; preview, snapshot, apply.
- **R2-Q9** Provider layer on Foundation Models' `LanguageModel` interface.
- **R2-Q10** Single-writer menu-bar app; MCP binary forwards to it.
- **R2-Q11** GRDB with UUID keys, soft deletes, timestamps.
- **R2-Q12** M5 Pro; M3+ only is acceptable.

### Round 3

- **R3-Q1** No Calendar edits or moves in v1; classification is SQLite metadata. Marker calendars v2 only if wanted.
- **R3-Q2** Someday stays in Reminders.
- **R3-Q3** macOS 27 on M3+; iOS app requires Apple Intelligence devices.
- **R3-Q4** v1 gets natural-language capture with preview and paste-a-list. No auto-rollover for undated tasks.

### Round 4

- **R4-Q1** Timed reminders are a **cue** (default: hidden until its time, then ranks high briefly; never missed) or an **appointment** (takes over Now like a calendar event, shows in Today's calendar part; if undone by end of day it appears in "Missed" in the next daily planning; no auto-rollover).
- **R4-Q2** v1 estimates: Codex Sol low in the background; Terra low selectable. v2: other models, and an Apple-only mode with a warning (section 8).
- **R4-Q3** De-dup: Apple on-device at capture; Codex batch during inbox processing and the Weekly Review.

## 7. Spikes (on test data only)

1. Identifier stability for reminders and events across iCloud sync, iPhone edits and resync; occurrence key.
2. Recurring reminders: identifier after completion; metadata carry-over.
3. Change detection cost with real data volume.
4. Structured location, MapKit ETA, private travel time read-only.
5. `codex exec` latency and usage with a JSON schema.
6. Reminders JSON snapshot and recreation into a test list.
7. Model evaluation: done on synthetic tasks; optionally repeat with ~50 real tasks.
8. Whether moving a reminder between lists keeps its identifier.
9. Onboarding test bed on a cloud Mac with fake data (C37).

## 8. v2 and later (not in v1)

### iOS app and SQLite sync (v2)

- Never sync the SQLite file through iCloud Drive (WAL files and conflict copies corrupt it). Sync records through CloudKit.
- **Cost:**
  - CloudKit needs the paid Apple Developer Program: **USD 99/year**. A free Personal Team cannot enable iCloud/CloudKit, and its builds expire after 7 days.
  - CloudKit storage for a personal app has no extra charge: private-database data counts against the user's own iCloud plan.
  - The libraries below are free and open source.
- **Options:**
  - **GRDB:** SQLite wrapper, SQL, migrations, observation; no sync. v1 choice.
  - **SQLiteData (Point-Free):** GRDB plus CloudKit sync via CKSyncEngine; least code; UUID keys and a separate sync-metadata database. Likely v2 choice.
  - **CKSyncEngine:** Apple's sync loop; full control; we write mapping and conflict handling.
  - **SwiftData with CloudKit:** simplest, least control, awkward to share with the MCP process.
- v1 rules that keep v2 cheap: UUID primary keys, soft deletes, update timestamps.
- Sync lives in the app (only it can hold the iCloud entitlement).
- With sync, Someday items could move from Reminders to SQLite.
- iOS app requires an Apple Intelligence device; the current iPhone 14 Pro Max does not qualify.

### Mobile through Dots (v2)

- Capture through OpenAI Dots via the MCP server. Dots need a remote MCP endpoint (Secure MCP Tunnel or public HTTPS); write access depends on the ChatGPT plan. In Oct 2026 dot-started tasks could not use local MCP tools (openai/codex#53136).

### Calendar marker calendars (v2, only if wanted)

- Calendar has no event-type field; supported markers are busy/free and calendar membership. Idea: "Time off", "Birthdays & anniversaries", "All-day notes" calendars, with onboarding moving misfiled events after a preview and backup. The built-in Birthdays calendar is read-only.

### week.fyi behaviours (v2)

- Keyword rules, weather per day and part of day, day parts, keyboard jump labels.

### Providers (v2/v3)

- v2: models beyond Codex (OpenRouter, Anthropic, Grok, Google, Chinese providers where terms allow) via the `LanguageModel` interface.
- v2: "Apple models only" mode with no subscription, with a notice that estimates and duplicate detection may be worse (basis: section 4 comparison).
- Re-run [`docs/research/model-eval/`](research/model-eval/) when Apple ships a new on-device model.
- v3: feedback forms and new users.

## Sources

- Aeon, Faber & Panaccio (2021), PLoS ONE: https://journals.plos.org/plosone/article?id=10.1371%2Fjournal.pone.0245066
- Sheeran et al. (2025), implementation intentions meta-analysis: https://www.tandfonline.com/doi/full/10.1080/10463283.2024.2334563
- Heylighen & Vidal (2008), GTD science: https://www.sciencedirect.com/science/article/abs/pii/S0024630108000848
- Leroy (2009): https://www.sciencedirect.com/science/article/abs/pii/S0749597809000399 ; Leroy & Glomb (2018): https://pubsonline.informs.org/doi/10.1287/orsc.2017.1184
- Zhu, Yang & Hsee (2018), mere urgency: https://academic.oup.com/jcr/article/45/3/673/4970262 ; replication: https://academic.oup.com/jcr/advance-article-abstract/doi/10.1093/jcr/ucag026/8817231
- Allen, GTD four criteria: https://gettingthingsdone.com/2023/01/choosing-what-to-do
- Burkeman: https://ideas.ted.com/10-ways-to-get-the-most-out-of-your-time-on-this-planet ; Newport: https://knowledge.wharton.upenn.edu/article/impact-vs-time-a-leaders-guide-to-slow-productivity/ ; Personal Kanban: https://personalkanban.com/learn/personal-kanban ; FVP: http://markforster.squarespace.com/blog/2021/11/16/the-final-version-perfected-fvp-instructions-reposted.html
- OmniFocus: https://support.omnigroup.com/documentation/omnifocus/universal/4.7/en/perspectives
- EventKit: https://developer.apple.com/documentation/eventkit/ekreminder ; https://developer.apple.com/documentation/eventkit/creating-a-recurring-event ; subtasks/sections: https://developer.apple.com/forums/thread/820848
- Calendar location and travel time: https://support.apple.com/guide/calendar/add-location-and-travel-time-to-events-icl43600/mac ; travel time private API: https://github.com/schappim/ekctl
- Reminders tag tools: https://github.com/k1sina/apple-reminders-mcp ; https://github.com/BRO3886/rem ; https://github.com/viticci/remctl ; https://github.com/vekaev/apple-reminders-calendar-mcp
- Codex: https://developers.openai.com/codex/non-interactive-mode ; https://developers.openai.com/codex/mcp
- Foundation Models: https://developer.apple.com/documentation/foundationmodels ; https://developer.apple.com/documentation/foundationmodels/detecting-available-apple-foundation-models ; https://developer.apple.com/foundation-models-framework
- CloudKit: https://developer.apple.com/documentation/cloudkit/cksyncengine ; https://github.com/pointfreeco/sqlite-data ; https://developer.apple.com/documentation/cloudkit/ckcontainer/privateclouddatabase ; Personal Team limits: https://zudo-tauri-wisdom.takazudomodular.com/docs/mobile/ios-signing-free-team
- OpenAI Dots and MCP: https://help.openai.com/en/articles/20001530-getting-started-with-your-dot ; https://help.openai.com/en/articles/12584461-connecting-custom-mcp-servers-in-chatgpt ; https://developers.openai.com/api/docs/guides/secure-mcp-tunnels ; https://github.com/openai/codex/issues/53136
- week.fyi tour: https://week.fyi/?panel=tour
