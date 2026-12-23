# Mascot packs

How a guide mascot and its lines are described, so art and sentences can be written in parallel and dropped in without code changes. The engine that reads this is `Sources/TaskPriorityGuide`; the behaviour rules (when the guide speaks, cooldowns, chattiness) are in the Amp document [Guide mascot and name](https://ampcode.com/artifacts/guide-mascot-and-name-92813fb2-c6af-40aa-bd20-f5d8b58e6fd8).

## Files

```
Sources/TaskPriorityGuide/Packs/
  generic.json          lines every mascot can say
  <id>/pack.json        one mascot: who it is and its own lines
design/mascot/
  siblings/<id>.png             full-body art (Tsunneko's is reference/cat.png)
  expressions/<id>-<mood>.png   six full-body expressions (cat-<mood> for Tsunneko)
  outfits/placements/<base>.json  an animal's or colour cat's 16 outfits, dressed by outfits/dress.py
App/TaskPriority/Assets.xcassets/
  <id>-idle.imageset            full body, shown when there is no mood
  <id>-<mood>.imageset          one per mood
```

A mascot is a folder; the folder name is its id. Adding one needs its folder, its seven image sets and nothing else.

## Shared occasions

Every animal and every colour cat wears all 16 occasions. Use `<guide>-<suffix>` (for example, `fox-lunarnewyear` or `tsunneko-red-christmas`) and theme `seasonal`. Name the variants after the guide and occasion (Kitsu · Lunar New Year, Hinoko · Christmas). Tsunneko's own seasonal cats keep their names, such as Noel. The owner can choose any occasion year-round.

Outfits are dressed from compact sources rather than painted per pose: `design/mascot/outfits/dress.py` puts the shared accessories on the guide's current seven poses and recolours its collar, so redrawing a base pose redraws its outfits too. `design/mascot/README.md` (Outfits) has the steps.

Keep the guide's voice, markings and frosted checkmark tag. Fit the accessory to the animal: Usami already has long ears, so give her an egg clip for Easter.

| Occasion | Suffix | Accessory | Collar |
|---|---|---|---|
| Spring | `spring` | Cherry blossom wreath | Pink |
| Summer | `summer` | Straw hat with sunglasses | Turquoise |
| Autumn | `autumn` | Beret with a maple leaf | Ochre |
| Winter | `winter` | Snowflake pompom beanie | Ice blue |
| New Year | `newyear` | Gold and violet striped party hat | Gold |
| Lunar New Year | `lunarnewyear` | Red and gold cap or lantern clip | Red |
| Valentine's Day | `valentine` | Red heart clip | Rose |
| St Patrick's Day | `stpatrick` | Green shamrock hat | Emerald |
| Easter | `easter` | Bunny ears or painted egg clip | Mint |
| Halloween | `halloween` | Purple witch hat | Pumpkin orange |
| Christmas | `christmas` | Santa hat | Red |
| Diwali | `diwali` | Marigold headband with a gold diya charm | Fuchsia |
| Eid al-Fitr | `eid` | Gold crescent and star clip | Deep teal |
| Hanukkah | `hanukkah` | Blue and silver dreidel clip | Royal blue |
| Birthday | `birthday` | Cake hat or polka-dot party cone | Pink |
| Graduation | `graduation` | Mortarboard with a gold tassel | Burgundy or royal blue |

## A mascot: `<id>/pack.json`

```json
{
  "id": "tsunneko",
  "name": "Tsunneko",
  "theme": "classic",
  "tone": "A tsundere cat: harsh first, sweet after, and always tells you the next step.",
  "intensity": "strict",
  "lines": {
    "taskCompleted": [
      { "id": "tsunneko.done.hmph", "mood": "smug", "text": "Done? Hmph. That was… adequate." }
    ]
  }
}
```

- `id`: lowercase letters, digits and `-`, same as the folder. It also names the art: `<id>-<mood>` and `<id>-idle`.
- `name`: shown in Settings and Help.
- `theme`: groups the Settings picker. One of `classic`, `colour`, `seasonal`, `animal`.
- `tone`: one sentence on the personality, shown under the picker. Every mascot is a tsundere (harsh, then sweet, always useful); the tone says how this one differs.
- `intensity`: `gentle`, `balanced` or `strict`. Not used by the engine yet.
- `lines`: this mascot's own lines, keyed by event id.

## Generic lines: `generic.json`

```json
{
  "lines": {
    "taskCompleted": [
      { "id": "generic.done.fine", "mood": "pleased", "text": "Fine. That one counts." }
    ]
  }
}
```

Generic lines must make sense from any mascot: no species, colour, season or name.

## A line

| Field | Required | Meaning |
|---|---|---|
| `id` | yes | Stable when the wording changes, so the no-repeat memory keeps working. Mascot lines start with `<mascot id>.`, generic lines with `generic.`; then the event and a short slug, such as `tsunneko.inbox.hoarding`. Unique across all packs. |
| `text` | yes | The sentence. `{name}` placeholders are filled from the app's state. |
| `mood` | yes | Which art to show: `smug`, `pleased`, `annoyed`, `worried`, `sleepy`, `proud`. |
| `when` | no | Tags that must all be set for the line to be eligible, such as `["milestone"]`. |

There are no weights. Write more lines for what should come up more often.

## Events

Event ids are the raw values of `GuideTrigger` (lowerCamelCase). Each event lists the placeholders and tags it can fill; a line may use only those. Situation tags (marked *) name which case of the event happened, so a line can be written for one case without a placeholder.

| Event | Placeholders | Tags |
|---|---|---|
| `overdue` | task, when (deadline); appointment, day (missed) | deadline*, missed* |
| `headsUp` | event, minutes, travel (commitment); task (cue); waiting, person (follow-up) | commitment*, cue*, followUp* |
| `ritualDue` | done | the ritual: dailyPlanning, shutdown, weeklyReview, annualReview |
| `overLimit` | projects, kind, limit (projects); goals, area, limit (goals); tasks, limit (plan); percent (hours) | projects*, goals*, plan*, hours* |
| `inboxGrowing` | count, days | |
| `projectStarving` | project, days, share, other | |
| `taskCompleted` | done, weekday, minutes | milestone |
| `freeGap` | minutes, event, task | short, long |
| `idle` | hours, task | idle, snoozed |
| `endOfDay` | done, time | nothingDone, goodDay |
| `statsMilestone` | count, days | total*, streak*, weekRecord*, dayRecord* (streak fills days; the others fill count) |
| `achievementUnlocked` | achievement, count (several) | several*, adoration* |
| `ritualFinished` | done | the ritual (as for ritualDue), plus finished* or skipped* |
| `goalClosed` | goal | achieved*, dropped* |
| `goalCheckedIn` | goal | onTrack*, slow*, stuck* |
| `inboxCleared` | count (the inbox's peak size) | |
| `projectSwapped` | project | |
| `taskDropped` | task, days (the task's age) | |
| `welcomeBack` | days, task | long, backlog |
| `weekRecap` | done, before | record, better, quiet (quiet leaves {done} unfilled) |
| `streaksSafe` | | (the last work day before any kind of days off: lines say the days off pause the *daily* streaks, not the Weekly Review's, never excuse today, and don't name a weekend or holiday) |

`taskCompleted` also sets `firstOfDay` and `clear` (nothing left on Now), alongside `milestone`. `GuideTrigger.placeholders` and `GuideTrigger.tags` are the source of truth for this table.

## How a line is picked

When an event speaks, the engine pools the chosen mascot's lines for that event with the generic lines for it. A line is eligible when every placeholder it uses is filled and every `when` tag is set. Among eligible lines not used in the last 7 days, it picks one at random; when all were used, the least recently used comes back.

A placeholder-free, tag-free line is eligible in every case of its event, so it must read well in all of them.

`achievementUnlocked` is the exception: a line tagged `several` (two or more unlocks at once; {achievement} is the first, {count} all of them) or `adoration` (a rare achievement) wins over the untagged praise lines whenever one fits. Shared lines never have `adoration`: adoration is said in the mascot's own voice, and a mascot without adoration lines falls back to its own praise lines. Tsunneko has both kinds; the other mascots fall back for now. The design behind achievement bubbles (the unlock queue, bursts, what happens when either feature is off, and the tone) is in the "Mascot reactions to achievements" section of the Amp document [Achievement system research](https://ampcode.com/artifacts/achievement-system-research-f9ce51a7-954c-4cd7-8bb0-0e3e913e368e). Some of it was not built, such as lines keyed by achievement id; where it differs from this file and the engine, they win.

## What every pack must pass

`swift test` fails when any of these break:

- Every mascot has its own lines, and `generic.json` at least one line, for every event.
- In every situation the engine can produce, each mascot has at least two distinct eligible own lines, and the generic pool has an eligible line.
- `streaksSafe` lines say "daily streak" and "days off" or "time off".
- Line ids are unique across all packs and carry the right prefix; braces close; placeholders and tags are ones the event fills.
- The app's asset catalog has `<id>-idle` and all six `<id>-<mood>` image sets for every mascot.

## Choosing a mascot

Settings › Guide has a Guide picker listing the bundled mascots by theme (Classic first, then Colour, Seasonal, Animal), plus Off. Seasonal has one submenu per guide, named after it, holding that guide's outfits. The chosen mascot's full-body art and tone show under it.

## Art delivery

Follow `design/mascot/README.md`. Deliver seven tightly trimmed transparent RGBA PNGs, about 400–512 px on the long side or larger. Keep the whole guide in every pose, including hats, ears, tail and feet. Run `design/mascot/export-app-art.sh <id>` to fit each figure inside 448 × 448 px, centered horizontally in a transparent 512 × 512 px cell with its feet at y=472, then scale the cell to the app's 176 × 176 px image (@2x of the 88 pt portrait).
