# Achievements: decisions and history

Between 11 and 23 December 2026 the "Achievements" work added badges the owner earns from what they actually did. This page records what shipped, where it lives in the repository, and what is still open. It also links the Amp documents that hold the research and the launch catalogue behind it.

**The code, `design/badges/README.md` and the Help text describe current behaviour.** The Amp documents below are historical. The research document's catalogue of about 60 ideas was replaced by the review's 38 badges, so check this page before acting on either one.

## What shipped

| Piece | Where it lives | Main commits |
| --- | --- | --- |
| Engine: 38 badges (23 visible, 15 hidden) and 76 milestones, earned from dated evidence, with a permanent ledger and a v13 migration | `Sources/TaskPriorityCore/Achievements.swift`, `Sources/TaskPriorityStore/AchievementStore.swift` and their tests | `18f162b` |
| Badge art: a frozen coin frame, one painted art per badge, checks, contact sheet and asset export | `design/badges/` (catalogue in `badges.json`, rules in its README) | `847c821`, `6b65405` |
| Guide reactions: a saved unlock queue, one bubble per burst, adoration lines held for later openings | `Sources/TaskPriorityGuide`, `docs/mascot-packs.md` | `2650cf9`, `8afb0c37` |
| App: the Achievements tab, badge detail, the Earn achievements setting, Help pages, and unlocks fed to the guide | `App/TaskPriority/AchievementsPane.swift`, `AppModel+Achievements.swift`, the `Badges` asset folder, `HelpContent.swift` | `a13d182`, `21c85ed` |

## Decisions

- **No Game Center.** It needs the paid developer program and an App Store release, and this app is signed with a Personal Team and never distributed.
- **Achievements are on by default, existing installs included.** Turning them off hides the tab and stops evaluation; turning them back on backfills.
- **A badge's date is when the owner did the thing, never when the app noticed.** A milestone without dated evidence is not awarded. Backfilled badges keep their real dates and are never announced.
- **Each badge keeps one fixed mascot on every tier.** Tiers show as pips on the rim and a gold rim on the top tier, with no art per tier. Each group has one accent colour, and objects never have faces.
- **Hidden badges show nothing until earned:** no locked coin, no empty slot, no count.
- **The selected guide announces unlocks, in one bubble per burst, and stays silent on Quiet.** The mascot on the coin is art only.

## Still open on 27 December 2026

- The floating guide balloon's achievement items: a **See achievements** button, the badge thumbnail and title under the line, and adoration bubbles that stay up 15 seconds instead of 8. They belong to step 10 of the v1 plan's section 7, built by [Build Margin/Meridian natively in the menu panel](https://ampcode.com/threads/T-01a294ac-b377-76ec-906e-70fdd4200063). Until then unlocks show in today's in-menu bubble.
- A badge earned by a Done replaces that Done's reaction only while its bubble is still on screen (8 seconds).
- Not built: an optional link from Stats Highlights to the Achievements tab.

## Amp documents

Both are workspace-visible Amp documents. Read them with Amp's artifact tool or in a browser.

| Document | What it holds | State |
| --- | --- | --- |
| [Achievement system research](https://ampcode.com/artifacts/achievement-system-research-f9ce51a7-954c-4cd7-8bb0-0e3e913e368e) | Four sections: engine and Game Center research, about 60 achievement ideas, the badge art system, and the guide's reactions with its tone guide and sample lines | Historical. The badge art and reaction sections match what shipped; the idea list and the engine sketch were replaced by the review |
| [Independent achievement review](https://ampcode.com/artifacts/independent-achievement-review-cc39a0c0-59e3-435c-807c-d71184fbfcc7) | Review of the research against the app, the 38-badge launch catalogue with thresholds and fixed mascots, and the evidence each milestone needs | Revision 11 is what shipped; `badges.json` and `Achievements.swift` hold the catalogue |

The work ran in the [Achievements Space](https://ampcode.com/threads/T-01a2663a-cf27-76b6-b772-eb5b53a47688) and its child threads; each commit's `Amp-Thread-ID` trailer names the thread that made it.
