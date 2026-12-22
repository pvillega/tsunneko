# Achievement badges

Every badge is the same painted coin (`frame/frame.png`) with one painted mascot scene on it. The frame never changes, and a script places the art, adds the shadow, tier pips and gold rim, and exports every size. Only the art is painted per badge, from one prompt template, with fixed reference images, and it must pass `check-badge.sh` and the contact-sheet review before it ships. The decisions behind this are in the "Badge art and a consistent style" section of the Amp document [Achievement system research](https://ampcode.com/artifacts/achievement-system-research-f9ce51a7-954c-4cd7-8bb0-0e3e913e368e). The launch catalogue (38 badges, 15 of them hidden, 76 milestones), its thresholds and each badge's fixed mascot come from [Independent achievement review](https://ampcode.com/artifacts/independent-achievement-review-cc39a0c0-59e3-435c-807c-d71184fbfcc7), revision 11.

## Files

- `frame/frame.png`: the coin, 1024 × 1024, transparent outside the circle. Painted once and frozen; never regenerate it. The glass disc has a radius of 434 px; the rim runs from 434 to 512. It was cut from a 1254 px painter output, trimmed to the circle and resized; the raw file is not kept.
- `badges.json`: one entry per achievement: `id`, `title`, `group`, `tiers` (thresholds, optional; a badge without them is a one-off), `hidden` (true for a surprise that shows nothing until earned), `mascot` (the badge's fixed mascot, the same on every tier), `subject` (the only free text in the prompt), `painted` (tool, date and references of the art, so a repaint can match them), and `art` to reuse another badge's art. The `id` is the English title in lowercase kebab case without apostrophes: "Rascal’s Keep Pile" is `rascals-keep-pile`. `accents` maps each group to its accent colour. `mascots` holds each mascot that may appear: its name and reference image, a fixed description for the prompt, and its own colours for the palette check. It has Tsunneko, the colour and seasonal Tsunnekos the catalogue uses, and the 16 animal guides. A new mascot needs an approved full-body image first, painted with the "new sibling" steps in `design/mascot/README.md`.
- `prompt-template.txt`: the painter prompt. `prompt.sh <id>` fills it from `badges.json`.
- `reference/seed-gift.png`: the first approved art, passed as a style reference with `design/mascot/reference/cat.png`. `reference/rejected-object-face.png` is a small thumbnail of a rejected art (an object with a face).
- `art/<id>.png`: the painted art, transparent, as the painter returned it.
- `make-badge.sh <id>`: builds `out/<id>.png` (or `out/<id>-t<n>.png` per tier), the `@512` app size, `out/gc/` Game Center files, and `out/<id>-locked.png` for visible badges.
- `export-assets.sh <folder>`: rebuilds every badge and writes one image set per milestone into an asset catalog folder, named `badge-<id>-t<tier>` with tiers counted from 1, so a one-off is `badge-<id>-t1`. Each set has the coin at 256 px (@1x) and 512 px (@2x). It replaces the `badge-*.imageset` folders already there and leaves anything else.
- `check-badge.sh <id> [art.png]`: measures the art (or a candidate file) against the rules below, after the same speck clean-up `make-badge.sh` does. It looks only at painted pixels: transparent corners, a compact shape, 20 to 60% of the disc covered, at least 60% of coloured pixels indigo-violet (not counting the mascot's own colours), at most 25% accent (also not counting the mascot's colours, so an orange or yellow guide is not read as all accent), at most 5% off palette, and alpha-weighted lightness 0.50 to 0.80. The limits come from the approved arts. Exit 1 on a failure.
- `check-catalog.sh`: checks `badges.json` as a whole (id naming, unique ids, groups, mascots and their references, art files, rising thresholds, hidden badges as one-offs) and prints the totals.
- `lib.sh`: the lookups and art clean-up the scripts share. They stop with a message when an id, group or mascot is missing from `badges.json`.
- `contact-sheet.sh [--rebuild]`: every badge in `badges.json` (first and top tier) at 128, 64 and 32 px on light and dark, plus the locked state of the visible badges, in `out/contact-sheet.png`, 13 coins to a row in catalogue order. It builds any badge missing from `out/`; `--rebuild` rebuilds them all.

`out/` is generated; it is not committed. Needs ImageMagick 7 and jq 1.6 or later (`brew install imagemagick jq`). The scripts run on the Mac's bash 3.2 and on bash 5.

## Rules every badge follows

- A round coin: the indigo `#4B3FE0` to violet `#A23BE8` rim from the app icon around the frosted glass disc of the cat's collar tag. The top tier of a tiered achievement gets a gold rim; nothing else changes the frame.
- The art is a soft matte vinyl toy, as the mascot is: chunky rounded shapes, light from the top left, subtle rim light, pastel shading, no ground shadow (the script adds one).
- Colours: lavender white `#EEEAFB`, indigo and violet for most of the art, plus the group's one accent colour on one part: rituals flame orange `#FF8A3D`, tasks sky blue `#4AA8FF`, projects rose pink `#FF7EB6`, goals leaf green `#3CC48A`, hidden surprises warm gold `#E8B23A`, hidden animal cameos sun yellow `#FFC93C`, hidden seasonal events berry red `#F0506E`. The mascot keeps its own colours.
- One subject, or a tight group of at most three parts, turned slightly to the viewer's left, with a compact silhouette. Every launch badge shows its fixed mascot with one recognizable prop, and two badges with the same mascot use different props.
- Objects have no faces. Only mascot characters have faces, and each is on-model: compare it with its reference image in `mascots`, and the cat also with `design/mascot/expressions/`.
- No text, letters or numbers in the art. Counts and years go in the title; tiers show as pips on the rim.
- One art per achievement, not per tier. Tiers are drawn by the script.

## Making a new badge (for agents)

1. Add the achievement to `badges.json` with its `id` (see above), `group`, `tiers`, `hidden` if it is a surprise, `mascot` and a one-line `subject`, and run `./check-catalog.sh`. Describe a thing, not a feeling: "Nagi, the turquoise cat, wearing a small skipper cap, pushing a folded paper boat off onto one small rounded wave".
2. Run `./prompt.sh <id>` and paint with Amp's painter tool (PNG, `background: transparent`). References, in this order: the badge's mascot reference from `mascots` (`design/mascot/reference/cat.png` when there is no mascot), then `reference/seed-gift.png`. Optionally a third: the closest `design/mascot/expressions/cat-<mood>.png` for a cat badge, or an approved art from the same group. Do not edit the prompt text; change the template instead (below).
3. Save the result as `art/<id>.png`, fill in its `painted` entry (add the model name if the tool reports one), and run `./check-badge.sh <id>`. Repaint on any failure rather than fixing pixels by hand. The painter's preview draws transparent areas black, so a soft glow can look like a black background; trust the corner check, which reads the file's real alpha.
4. Run `./contact-sheet.sh --rebuild` and inspect the sheet. Repaint if the new badge stands out from its neighbours, an object has a face, a mascot is off-model, or the art does not read at 64 px.
5. Show the owner the new badge in the contact sheet before adding it to the app, then run `./export-assets.sh <asset folder>` to write the app's image sets.

## Changing the style

The template, the frame and the accents are the style. Changing any of them changes every badge, so repaint and rebuild the whole set in one go, and update this README and the research document's section together. Adding a group means adding an accent that differs clearly from the seven above.

## Sizes

- App: `out/<id>@512.png` (or `-t<n>@512`), 256 × 256 points at @2x. Show badges at 48 points or more; at 32 points mascot scenes stop reading and tier pips vanish, so show the tier as text too.
- App asset catalog: `export-assets.sh` writes `badge-<id>-t<tier>.imageset` at 256 px @1x and 512 px @2x.
- Locked: the app draws it from the unlocked image (`.grayscale(1).opacity(0.45)` in SwiftUI); `out/<id>-locked.png` previews it for visible badges. Hidden achievements show nothing until earned: no placeholder coin, no empty slot, no count, and the scripts make no locked image for them. Once earned they show the normal badge.
- Game Center: `out/gc/<id>.png`, 1024 × 1024 RGB with no transparency. Game Center masks a circle the size of the image, which is exactly the coin.
