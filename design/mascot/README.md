# Mascot art

Source art, generation templates and the 3D rig for Tsunneko's guide mascots. The approved style is the **painted** soft vinyl-toy cat (an image model's 3D-looking render). The Blender rig is a secondary tool: rougher than the painting, useful for idle loops and turnarounds. The decisions behind the look, behaviour and lines are in the Amp document [Guide mascot and name](https://ampcode.com/artifacts/guide-mascot-and-name-92813fb2-c6af-40aa-bd20-f5d8b58e6fd8).

## Files

- `reference/cat.png`: the approved cat (direction A), full body, transparent, 1199 × 1312. The first reference image for every new piece of art.
- `reference/cat-expressions-sheet.png`: the six moods in a 3 × 2 sheet (1536 × 1024), painted from `cat.png`. The second reference for any new expression.
- `expressions/cat-<mood>.png`: the six moods cut from the sheet (about 512 × 512, transparent): smug, pleased, annoyed, worried, sleepy, proud. These are the cat's art states.
- `siblings/<id>.png` and `expressions/<id>-<mood>.png`: the animal guides painted from `cat.png`: fox, bunny, penguin, gecko, hedgehog and axolotl. Their fur, collar and personality are in *Animal guides* below.
- `siblings/tsunneko-<colour>.png` and `expressions/tsunneko-<colour>-<mood>.png`: the colour cats, Tsunneko recoloured with its pose, face and collar tag kept: red (Hinoko), yellow (Kinako), green (Matcha), blue (Aoi), pink (Momo) and slate (Sumi). Each sheet was painted from the colour cat's full body with `reference/cat-expressions-sheet.png` as a second reference for layout and poses.
- `siblings/tsunneko-<season>.png` and `expressions/tsunneko-<season>-<mood>.png`: the seasonal Tsunnekos, the same cat with a seasonal accessory and collar: christmas (Noel), halloween (Hex), easter (Bun), summer (Sol), winter (Yuki), spring (Sakura), autumn (Momiji), valentine (Kokoro) and newyear (Kira). Hats and bunny ears reach above the cat's ears.
- `rig/mascot.py`: procedural Blender 4.5 script that builds a mascot on the shared rig and renders a turnaround, the expressions, a 3 s idle loop, a lineup, or exports glb, usdz and blend.
- `rig/run_all.sh`: runs every mode into `rig/r/` (generated output, not committed).
- `rig/cat-idle-sheet-256.webp`: the cat's idle loop from the rig, 72 frames at 24 fps in a 12 × 6 grid of 256 px cells.

## Rules every guide follows

- Same chibi proportions as the cat: big round head, small floating body with no ground, small paws, same eye size and placement.
- Same render: soft matte vinyl toy, soft studio lighting, subtle rim light, transparent background, no text.
- Shared brand detail: a collar with a frosted glass checkmark tag. Only the collar colour changes.
- Faces three-quarters to the viewer's left. The app mirrors the sprite when the panel flips sides, so the tag must still read when mirrored.
- Every guide ships the same states: smug, pleased, annoyed, worried, sleepy, proud, plus an idle loop. The pack test fails a guide that lacks one.
- Sprite frame: a 256 × 256 point cell (512 px at @2x). Head centre at 38% from the top, feet at 92%. Ears may reach into the top 8%; tails stay inside the cell. That keeps the speech bubble anchored in the same place for every guide.
- Palette anchors: the app icon's indigo `#4B3FE0` to violet `#A23BE8`. Cat fur `#EEEAFB`, the animal guides as in their table; colour cats red `#E8676B`, yellow `#F5D565`, green `#A9D49B`, blue `#86BDF0`, pink `#F5A3C7`, slate `#7A809C`. A new guide picks a fur colour that differs clearly from these and reads on light and dark menus.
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

## Making a new guide (for agents)

1. Agree the species, fur colour, collar colour and one-line personality with the owner.
2. Paint the full-body concept with the "new sibling" template below, passing `reference/cat.png`. Show it to the owner next to `reference/cat.png` before going on.
3. Paint its expression sheet with the "expression sheet" template, passing the new full-body image. Cut it into six files with the command below and name them `<id>-<mood>.png`.
4. Inspect every cut at 120 points wide on a light and a dark background. Redo any mood that drifts off-model (wrong colours, missing collar tag, different proportions) instead of keeping it.
5. Optional idle loop: add the guide to `SPECS` and `EARS` in `rig/mascot.py`, render `idle` with `MASCOT=<id>`, and build its sheet (below). Otherwise the app falls back to a still with its SwiftUI bob.
6. Put the full-body image in `siblings/` (or `reference/` once it ships) and the cuts in `expressions/`. Then run `design/mascot/export-app-art.sh <id>` to write the app's image sets, and add the pack's `pack.json` with its lines, as `docs/mascot-packs.md` describes.

Use Amp's painter tool or another image model that takes reference images, always with a transparent background. Painter prompts are not deterministic: generate, inspect, and regenerate rather than editing pixels by hand.

## Painting templates

These are the prompts that produced the files here. Replace the parts in braces.

### A new sibling guide

References: `reference/cat.png`.

> Concept art of a new mascot for the same macOS app, designed as a sibling of the cat in the reference image. Keep exactly the same art style, render quality, lighting, chibi proportions (same big round head size, same small floating body, same small paws, same eye size and placement), and the same collar with a frosted glass checkmark tag, collar coloured {colour}. Change the species to a small {species}: {fur colour with hex}, {muzzle and chest}, {ears}, {tail}, {eye colour}. Personality: {one line}, {matching face and pose}. Floating, full body, centered, generous padding. No text. Transparent background.

### An expression sheet

References: the guide's full-body image.

> Character expression sheet for the {species} mascot in the reference image. Keep the character identical: {fur colour and markings}, {ears and tail}, {eye colour}, {collar colour} collar with frosted glass checkmark tag, same soft Apple-style 3D render and lighting. Show six head-and-shoulders busts in a 3 by 2 grid, evenly spaced, same size and same camera angle, each clearly separated with empty space: top row left to right: SMUG (half-lidded eyes, one brow raised, sly closed-mouth smirk), PLEASED (eyes closed in happy upturned arcs, small smile, blush, ears perky), ANNOYED (narrowed eyes glaring sideways, furrowed brows, puffed cheek, ears flattened back, small anger cross mark). Bottom row: WORRIED (big glossy eyes, brows tilted up, wobbly mouth, ears drooping, small sweat drop), SLEEPY (eyes nearly shut, yawning mouth, ears relaxed, tiny 'z' bubble shape), PROUD (chin up, eyes closed, confident grin, paw on chest, tiny sparkle). No text labels. Transparent background.

Cut a 1536 × 1024 sheet into six cells, left to right then top to bottom:

```sh
i=0
for m in smug pleased annoyed worried sleepy proud; do
  magick sheet.png -crop 512x512+$(( (i%3)*512 ))+$(( (i/3)*512 )) -trim +repage "<id>-$m.png"
  i=$((i+1))
done
```

### One new expression or state

References: the guide's full-body image and its expression sheet.

> Single head-and-shoulders bust of the {species} mascot in the reference images. Keep the character identical: {fur, ears, tail, eyes, collar}, same soft Apple-style 3D render, lighting and camera angle as the expression sheet. Expression: {MOOD IN CAPITALS} ({eyes}, {brows}, {mouth}, {ears}, {optional small overlay such as a sparkle or sweat drop}). No text. Transparent background.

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
