# Mascot packs

How a guide mascot and its lines are described, so art and sentences can be written in parallel and dropped in without code changes. The engine that reads this is `Sources/TaskPriorityGuide`; the behaviour rules (when the guide speaks, cooldowns, chattiness) are in the Amp document [Guide mascot and name](https://ampcode.com/artifacts/guide-mascot-and-name-92813fb2-c6af-40aa-bd20-f5d8b58e6fd8).

## Files

```
Sources/TaskPriorityGuide/Packs/
  generic.json          lines every mascot can say
  <id>/pack.json        one mascot: who it is and its own lines
design/mascot/
  siblings/<id>.png             full-body art (Tsunneko's is reference/cat.png)
  expressions/<id>-<mood>.png   the six mood busts
App/TaskPriority/Assets.xcassets/
  <id>-idle.imageset            full body, shown when there is no mood
  <id>-<mood>.imageset          one per mood
```

A mascot is a folder; the folder name is its id. Adding one needs its folder, its seven image sets and nothing else.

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

Events being added (agreed with the events work; each needs lines for every situation before it lands):

| Event | Placeholders | Tags (situations) |
|---|---|---|
| `statsMilestone` | count, days | total, streak, weekRecord, dayRecord (streak fills days; the rest fill count) |
| `achievementUnlocked` | achievement | none |
| `ritualFinished` | done | one ritual kind, plus `skipped` when skipped: 8 situations |
| `goalClosed` | goal | achieved, dropped |
| `goalCheckedIn` | goal | onTrack, slow, stuck |
| `inboxCleared` | count (peak size) | none |
| `projectSwapped` | project | none |
| `taskDropped` | task, days (age) | none |
| `welcomeBack` | days, task | long, backlog: none, long, backlog, both |
| `weekRecap` | done, before | record, better, quiet, or none |

`taskCompleted` also gets the tags `firstOfDay` and `clear` (nothing left on Now), which can combine with `milestone`.

## How a line is picked

When an event speaks, the engine pools the chosen mascot's lines for that event with the generic lines for it. A line is eligible when every placeholder it uses is filled and every `when` tag is set. Among eligible lines not used in the last 7 days, it picks one at random; when all were used, the least recently used comes back.

A placeholder-free, tag-free line is eligible in every case of its event, so it must read well in all of them.

## What every pack must pass

`swift test` fails when any of these break:

- Every mascot has at least one own line, and `generic.json` at least one line, for every event.
- In every situation the engine can produce, each mascot has an eligible own line and the generic pool has an eligible line.
- Line ids are unique across all packs and carry the right prefix; braces close; placeholders and tags are ones the event fills.
- The app's asset catalog has `<id>-idle` and all six `<id>-<mood>` image sets for every mascot.

## Choosing a mascot

Settings › Guide has a Guide picker listing the bundled mascots by theme (Classic first, then Colour, Seasonal, Animal), plus Off. The chosen mascot's full-body art and tone show under it.

## Art delivery

Follow `design/mascot/README.md`: full body in `siblings/<id>.png`, mood busts in `expressions/<id>-<mood>.png`, transparent PNG, about 512 px. `design/mascot/export-app-art.sh <id>` writes the app's image sets from those files.
