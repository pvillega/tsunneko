# Mascot art

Source art, generation templates and the 3D rig for Tsunneko's guide mascots. The approved style is the **painted** soft vinyl-toy cat (an image model's 3D-looking render). The Blender rig is a secondary tool: rougher than the painting, useful for idle loops and turnarounds. The decisions behind the look, behaviour and lines are in the Amp document [Guide mascot and name](https://ampcode.com/artifacts/guide-mascot-and-name-92813fb2-c6af-40aa-bd20-f5d8b58e6fd8).

How the guides of December 2026 were made, and what was still open, is in *The New Mascots archive review* below.

## Files

- `reference/cat.png`: the approved cat (direction A), full body, transparent, 1199 × 1312. The first reference image for every new piece of art.
- `reference/cat-expressions-sheet.png`: the six moods in a 3 × 2 sheet (1536 × 1024), painted from `cat.png`. The second reference for any new expression.
- `expressions/cat-<mood>.png`: the six moods cut from the sheet (about 512 × 512, transparent): smug, pleased, annoyed, worried, sleepy, proud. These are the cat's art states.
- `siblings/<id>.png` and `expressions/<id>-<mood>.png`: the 16 animal guides painted from `cat.png`: fox, bunny, penguin, gecko, hedgehog, axolotl, owl, cockatiel, crocodile, turtle, raccoon, bee, ladybug, octopus, pufferfish and bat. Their fur, collar and personality are in *Animal guides* below.
- `siblings/tsunneko-<colour>.png` and `expressions/tsunneko-<colour>-<mood>.png`: the 12 colour cats, Tsunneko recoloured with its pose, face and collar tag kept: red (Hinoko), yellow (Kinako), green (Matcha), blue (Aoi), pink (Momo), slate (Sumi), orange (Mikan), purple (Sumire), black (Kuro), white (Shiro), turquoise (Nagi) and cocoa (Cacao). Each sheet was painted from the colour cat's full body with `reference/cat-expressions-sheet.png` as a second reference for layout and poses.
- `siblings/tsunneko-<occasion>.png` and `expressions/tsunneko-<occasion>-<mood>.png`: Tsunneko's own 16 occasions, painted with the accessory and collar: spring (Sakura), summer (Sol), autumn (Momiji), winter (Yuki), newyear (Kira), lunarnewyear (Deng), valentine (Kokoro), stpatrick (Clover), easter (Bun), halloween (Hex), christmas (Noel), diwali, eid and hanukkah (named Tsunneko · Diwali and so on), birthday (Pip) and graduation (Dean). Hats and bunny ears reach above the cat's ears.
- `outfits/`: every animal and colour cat in all 16 occasions (`<id>-<occasion>`, such as `owl-christmas` or `tsunneko-red-christmas`), built from compact sources instead of painted per pose. See *Outfits* below.
- `cut.py`: cuts painted figures out of a painter image into trimmed transparent PNGs, dropping a neighbour's stray ear or tail and the haze around each figure (`uv run --with pillow --with numpy --with scipy design/mascot/cut.py IMAGE COLS HEIGHT OUT…`). The colour cats' annoyed poses were repainted one at a time with the "one new expression" template, passing the cat's `siblings/` image and `expressions/cat-annoyed.png`, then cut with it.
- `rig/mascot.py`: procedural Blender 4.5 script that builds a mascot on the shared rig and renders a turnaround, the expressions, a 3 s idle loop, a lineup, or exports glb, usdz and blend.
- `rig/run_all.sh`: runs every mode into `rig/r/` (generated output, not committed).
- `rig/cat-idle-sheet-256.webp`: the cat's idle loop from the rig, 72 frames at 24 fps in a 12 × 6 grid of 256 px cells. The app doesn't use it: guides are stills that the app bobs gently.

## Rules every guide follows

- Same chibi proportions as the cat: big round head, small floating body with no ground, small paws, same eye size and placement.
- Same render: soft matte vinyl toy, soft studio lighting, subtle rim light, transparent background, no text.
- Shared brand detail: a collar with a frosted glass checkmark tag. Only the collar colour changes.
- Match the three-quarter pose in `reference/cat.png`. The guide sits to the left of the text and looks toward it.
- Every guide ships seven full-body stills: idle, smug, pleased, annoyed, worried, sleepy and proud. Keep the camera and proportions consistent across all seven.
- Deliver tightly trimmed transparent RGBA PNGs, about 400–512 px on the long side or larger. Include the whole silhouette, even tall hats, ears and tails. The exporter fits it inside 448 × 448 px, centered horizontally in a transparent 512 × 512 px cell with its feet at y=472, so the guide stays level beside its speech. It then scales the cell to 176 × 176 px, @2x of the 88 pt portrait that the menu and Settings draw. Keep the design files at full size: they are the source for a larger export if the portrait grows. The images are lossless. Apple's lossy compression would cut the compiled catalog from 23.0 to 11.3 MB with slightly softer fine lines; it was offered in December 2026 and the owner hasn't chosen it.
- Palette anchors: the app icon's indigo `#4B3FE0` to violet `#A23BE8`. Cat fur `#EEEAFB`, the animal guides as in their table; colour cats red `#E8676B`, yellow `#F5D565`, green `#A9D49B`, blue `#86BDF0`, pink `#F5A3C7`, slate `#7A809C`, orange `#FF9138`, purple `#AB70EC`, black `#292438`, white (snow white with silver ear tips and icy blue eyes), turquoise `#1AC4C6`, cocoa `#995D40`. A new guide picks a fur colour that differs clearly from these and reads on light and dark menus.
- Each guide has one personality line (the cat is a tsundere: harsh, then sweet, always useful) that its pack's lines follow.

## Animal guides

Every sibling is still a tsundere (harsh, then sweet, always useful); the line says how its flavour differs from the cat's.

| id | Name | Fur | Collar | Personality |
| --- | --- | --- | --- | --- |
| `fox` | Kitsu | orange `#F4A66C`, cream muzzle, plum ear tips | indigo `#4B3FE0` | Sly and teasing: mocks your plan with a smirk, then quietly hands you the better one. |
| `bunny` | Usami | icy blue `#DCEFF6`, lavender ears | sky blue `#4E9FDB` | Flustered: panics and scolds when the day overflows, then fiercely guards your rest. |
| `penguin` | Pengo | slate navy `#3D4A6B`, cream face and belly | marigold `#F5B83D` | Stiff and formal: lectures about punctuality like a butler, then admits it was worried you'd be late. |
| `gecko` | Yamo | mint `#8FD9A8`, teal spots | magenta `#D94FA3` | Deadpan: "whatever, I'm just on the wall", yet notices every small thing you finished. |
| `hedgehog` | Harri | cocoa spines `#9A6A4F`, cream face `#F6E6D2` | teal `#2BB3A3` | Prickly: bristles at every new task, goes soft the moment you finally rest. |
| `axolotl` | Upa | pink `#F7B6CF`, coral gills `#E8638F` | violet `#7A4FE0` | Sulky and dreamy: pouts that you never take breaks, cheers loudest when you do, and reminds you a bad day regrows. |
| `owl` | Fuku | cinnamon brown, cream heart-shaped face | indigo | A stern librarian: fines you for overdue tasks in minutes, then saves you the best seat. |
| `cockatiel` | Pico | pale lemon, orange cheeks, swept crest | turquoise | Showy: mocks your timing, then whistles you back in on the beat. |
| `crocodile` | Wani | jade, short rounded snout, tiny teeth | tangerine | Snappy: bites big plans down to size and grins at every little win. |
| `turtle` | Kame | olive, amber shell, small flippers | purple | Stubborn: scoffs at sprints and swims beside you for the long haul. |
| `raccoon` | Rascal | charcoal grey with a mask, striped tail | ruby | Heckles your hoard, then digs out the one thing worth keeping. |
| `bee` | Mitsu | golden with dark brown stripes, ball-tipped antennae, icy wings | violet | Bossy: fusses over wasted trips and saves the best honey for your break. |
| `ladybug` | Dot | red wing cases with black dots, dark plum head, peach face | mint | Fussy: spots every tiny mistake and secretly keeps a tally of your wins. |
| `octopus` | Tako | coral orange, tiny curled tentacles | teal | Frazzled: boasts about juggling eight things and insists you stick to one. |
| `pufferfish` | Fugu | turquoise, cream belly, soft cone spikes | orange | Prickly: swells up at every extra demand and guards your breathing room. |
| `bat` | Yoru | dark mulberry purple, pale mauve tummy, tiny fangs | gold | Grouchy, with sensitive ears: hears every excuse and stays up to guard your sleep. |

The ten newer animals' colours were painted from words, without hex codes; sample their art when a new guide needs to differ from them.

## Making a new guide (for agents)

1. Agree the species, fur colour, collar colour and one-line personality with the owner.
2. Paint the full-body concept with the "new sibling" template below, passing `reference/cat.png`. Show it to the owner next to `reference/cat.png` before going on.
3. Paint its expression sheet with the "expression sheet" template, passing the new full-body image. Cut it into six files with the command below and name them `<id>-<mood>.png`.
4. Inspect every cut at 120 points wide on a light and a dark background. Redo any mood that drifts off-model (wrong colours, missing collar tag, different proportions) instead of keeping it.
5. Put the idle image in `siblings/<id>.png` and the cuts in `expressions/`. Run `design/mascot/export-app-art.sh <id>` to write the app's image sets, then add the pack's `pack.json` with its lines as `docs/mascot-packs.md` describes. The exporter reads Tsunneko's idle from `reference/cat.png` and its moods from `expressions/cat-<mood>.png`.

Use Amp's painter tool or another image model that takes reference images, always with a transparent background. Painter prompts are not deterministic: generate, inspect, and regenerate rather than editing pixels by hand.

## Outfits

Every animal and colour cat wears the 16 shared occasions in `docs/mascot-packs.md`. Outfits are dressed, not painted: `outfits/dress.py` takes the guide's current seven poses, recolours the collar to the occasion's colour, and puts the occasion's accessory on the head, so a redrawn base pose redraws its outfits too. Only the compact sources are committed:

- `outfits/hats.png`, `outfits/hats-b0.png` to `hats-b2.png` and `outfits/egg.png`: the painted accessories, cut in the order `outfits/placements/README.md` lists. Kitsu, Usami, Pengo, the newer animals and the colour cats wear `hats.png`; Yamo, Harri and Upa wear the `hats-b` sheets.
- `outfits/placements/<base>.json`: where the accessories sit on one guide and which collar to recolour. The schema is in `outfits/placements/README.md`.

Dress and export a guide's outfits, then check its contact sheets on light and dark:

```sh
uv run design/mascot/outfits/dress.py --sheet /tmp/sheets owl
for o in spring summer autumn winter newyear lunarnewyear valentine stpatrick easter halloween \
  christmas diwali eid hanukkah birthday graduation; do design/mascot/export-app-art.sh owl-$o; done
```

`dress.py` writes the full-size poses to `outfits/build/<id>/` (not committed), and `export-app-art.sh` reads them from there. A new accessory or occasion is painted with the "outfit or accessory" template below onto a sheet, and needs the owner's approval like a new guide. Tsunneko's own occasions are painted, not dressed.

The owner approved the dressed outfits on 23 Dec 2026, from these Amp review pages with their contact sheets:

- [Newer animals' outfits](https://ampcode.com/artifacts/newer-animals-outfits-b7f5da9e-f546-44b4-a7d4-311ca5b877cb): the 160 outfits of Fuku, Pico, Wani, Kame, Rascal, Mitsu, Dot, Tako, Fugu and Yoru, and how each accessory is fitted to them. pvillega: "Approved, but move Yoru's Easter egg clip to bunny ears", so `placements/bat.json` has no `eggclip` swap and Yoru wears the default bunny ears.
- [Colour cat outfits approval](https://ampcode.com/artifacts/colour-cat-outfits-approval-de112a4f-ae01-44a4-93bf-401620af130f): the 192 colour-cat outfits, the ten repainted annoyed poses, and the eight collars that take another colour where the occasion's colour nearly matches the fur (the `collars` overrides in the colour cats' placement files). pvillega: "Approved, ship the annoyed fixes and all 192 outfits including the replacement colalrs when there are clashes".

The repository is the source of truth for the outfits: `dress.py --sheet` regenerates the contact sheets those pages show.

## The New Mascots archive review

The Amp document [New Mascots archive review](https://ampcode.com/artifacts/new-mascots-archive-review-b48716d4-658b-4c73-945a-077a153c76a2) checks the 141 guides at [`2229923e`](https://github.com/Miren-fleet/task-priority/commit/2229923e343857ddc17486e07d7d868b0b47865cea70f0b6f727a6ee050adf9f), thread by thread and commit by commit. Its two art findings and the missing outfits were fixed later: the original six animals' outfits on their current poses, with Yamo's head spots, in `08919946`; the ten cats' annoyed pose in `03a0410c`; and the outfits for the newer animals and every colour cat in `c21d7e7c`. Its other questions are still the owner's to answer: lossy compression (see *Rules every guide follows*), idle loops, sign-off on the base looks of the 20 guides added after the first six animals, and whether Tsunneko's Diwali, Eid al-Fitr and Hanukkah outfits get their own names.

The review shows each art finding in an image. Its original files were made in the reviewing thread's orb and are kept only in that document. Both were ImageMagick montages of the app's 176 px images at `2229923e`, and this rebuilds equivalent images from that commit (same inputs, order and layout; it gives the originals' sizes, 828 × 414 and 540 × 540, but was not compared with them pixel by pixel):

```sh
rev=2229923e343857ddc17486e07d7d868b0b47865cea70f0b6f727a6ee050adf9f   # a later commit shows the fixes
out=$PWD; d=$(mktemp -d)
git archive $rev App/TaskPriority/Assets.xcassets | tar -x -C $d
cd $d/App/TaskPriority/Assets.xcassets
# Idle then annoyed: Tsunneko, Kuro, Cacao, Nagi, Shiro, Sumire, Deng, Clover, Hinoko.
f=; for i in tsunneko tsunneko-black tsunneko-cocoa tsunneko-turquoise tsunneko-white tsunneko-purple \
  tsunneko-lunarnewyear tsunneko-stpatrick tsunneko-red; do f="$f $i-idle.imageset/$i-idle.png $i-annoyed.imageset/$i-annoyed.png"; done
magick montage $f -background '#2a2a2e' -tile 6x -geometry 132x132+3+3 $out/themed-cats-annoyed.png
# Rows base Yamo, Spring, Christmas; columns smug, annoyed, worried.
f=; for i in gecko gecko-spring gecko-christmas; do for m in smug annoyed worried; do f="$f $i-$m.imageset/$i-$m.png"; done; done
magick montage $f -background '#cfcfd4' -tile 3x -geometry 176x176+2+2 $out/gecko-base-vs-seasonal.png
rm -rf $d
```

At `2229923e` the first image shows the newer cats' annoyed heads wider than their idle, with flat ears, and the second shows seasonal Yamo without the base gecko's teal head spots. Full-size sources at the same commit are under `design/mascot/siblings/` and `design/mascot/expressions/` (such as `tsunneko-black-annoyed.png`, `gecko-spring-smug.png`).

## Painting templates

These are the prompts that produced the files here. Replace the parts in braces.

### A new sibling guide

References: `reference/cat.png`.

> Concept art of a new mascot for the same macOS app, designed as a sibling of the cat in the reference image. Keep exactly the same art style, render quality, lighting, chibi proportions (same big round head size, same small floating body, same small paws, same eye size and placement), and the same collar with a frosted glass checkmark tag, collar coloured {colour}. Change the species to a small {species}: {fur colour with hex}, {muzzle and chest}, {ears}, {tail}, {eye colour}. Personality: {one line}, {matching face and pose}. Floating, full body, centered, generous padding. No text. Transparent background.

### An expression sheet

References: the guide's full-body image.

> Paint six complete floating {species} figures in a 3 × 2 grid on a transparent 1536 × 1024 sheet. Match the reference's {markings, eyes, collar and accessories}, frosted glass checkmark tag, soft vinyl finish, lighting and camera angle. Center one full body per square with clear space around ears, hat, tail and both feet. Top row: smug (half-lidded eyes, one brow raised, sly smirk), pleased (happy closed eyes, smile, blush, perky ears), annoyed (narrowed eyes, furrowed brows, frown). Bottom row: worried (big glossy eyes, raised inner brows, wobbly mouth), sleepy (eyes shut, yawning), proud (chin up, confident grin, paw on chest). No ground, shadows beneath the feet, symbols or labels.

Cut a 1536 × 1024 sheet into six cells, left to right then top to bottom:

```sh
i=0
for m in smug pleased annoyed worried sleepy proud; do
  magick sheet.png -crop 512x512+$(( (i%3)*512 ))+$(( (i/3)*512 )) +repage -trim +repage "<id>-$m.png"
  i=$((i+1))
done
```

### One new expression or state

References: the guide's full-body image and its expression sheet.

> Single full-body portrait of the floating {species} mascot in the reference images. Keep the character identical: {fur, ears, tail, eyes, collar and accessories}, same soft vinyl render, lighting and camera angle as the expression sheet. Expression: {mood, eyes, brows, mouth, ears}. Leave clear space around the entire figure. No text. Transparent background.

### An outfit or accessory

References: the guide's full-body image, plus the expression to dress.

> The {species} mascot in the reference image, identical character, pose, render and lighting. Add {accessory}, small and simple enough to read at 120 points wide, without covering the eyes. No text. Transparent background.

## The 3D rig

`rig/mascot.py` builds every guide from one skeleton (Root > Body > Head > ears, eyes with lids, brows, mouth; Body > four tail bones). Head and body sizes are fixed; a guide is a `SPECS` entry (fur, accents, inner ear, iris, nose, collar, whisker colours, ear and tail kind, muzzle) plus an `EARS` entry. Expressions are `EXPR` entries (lid angle, gaze, brows, mouth shape, ear pose, head tilt, blush). Rendering uses Cycles on the CPU with a transparent film.

It needs Blender 4.5 LTS (tested with 4.5.3). The official build is x86-64 Linux or macOS; on an arm64 orb, run it on a Mac satellite or an x64 orb.

```sh
# one mode: MODE OUT RES SAMPLES; MASCOT picks the SPECS entry (default cat)
MASCOT=cat blender -b --factory-startup --python rig/mascot.py -- idle rig/r/idle 320 20
# every mode into rig/r/
BLENDER=/path/to/blender rig/run_all.sh
```

Modes: `turnaround` (8 views, 45° apart), `expr` (one PNG per `EXPR` entry), `idle` (72 frames, 24 fps: bob, ear twitch, blink, tail flick), `lineup` (fox, cat, bunny side by side), `export` (glb, usdz, blend).

Build an idle sprite sheet from the frames:

```sh
magick rig/r/idle/idle_*.png -resize 256x256 miff:- | magick montage - -tile 12x6 -geometry 256x256+0+0 -background none sheet.png
magick sheet.png -quality 85 -define webp:alpha-quality=90 <id>-idle-sheet-256.webp
```

Known limits: the procedural model is much rougher than the painting, so use it for motion, not for stills the owner sees up close. SceneKit drops its vertex colours and animation when it loads the USDZ, which is why the app ships sprites rather than a live 3D scene.
