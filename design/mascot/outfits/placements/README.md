# Outfit placements

One file per base guide, `<base>.json`, read by `../dress.py <base>`. Sizes and offsets are in pixels of a pose scaled to 480 px tall, for a head 278 px wide; `dress.py` scales them to each pose's head.

```json
{
  "base": "owl",
  "collar": { "hue": [235, 290], "saturation": 100, "band": [0.38, 0.62] },
  "head": { "across": 0.5, "skull": 0.6, "scale": 1.0 },
  "nudge": { "proud": [0, -8], "witchhat": [4, 6], "santahat proud": [0, 3] }
}
```

- `base`: the base guide's id, the same as the file name.
- `collar.hue`: the base collar's hue range in degrees; `[340, 15]` wraps through red. `collar.saturation`: minimum saturation, 0–255; keep it above the frosted tag's, so the tag keeps its colour. `collar.band`: where the collar can be, as fractions of the pose height. Only wide, flat pieces in that range, plus pieces at their height, count as collar, which keeps eyes of the same colour out. `collar.flat` (default 1.4) is the width-to-height ratio a piece needs to count as flat; lower it when paws hide the middle and only curved ends show. `collar.min` (default 30) is the smallest flat piece in pixels to keep.
- `head.across`: where to centre the accessory across the head's widest row, 0 at its left edge and 1 at its right. `head.skull`: how wide (fraction of the head) the opaque run through that column must be to count as skull, so ears, antennae, crests and spikes are skipped. `head.rows` (default 0.6): the top fraction of the pose that holds the head, lower when wings or fins below it are wider. `head.scale` (default 1): size of every accessory. `head.clipSide` (default left): `right` puts the heart, crescent, dreidel and egg clips on the other side.
- `nudge` (optional): `[dx, dy]` added to an accessory's place, keyed by mood (`proud`), accessory (`witchhat`, or `clip` for the heart, crescent, dreidel and egg clips) or both (`santahat proud`, `clip proud`); all matching keys add up. Positive `dy` is down.
- `size` (optional): `{ "<accessory>": factor }` scales one accessory.
- `accessories` (optional): `{ "<occasion>": "<accessory>" }` swaps an occasion's accessory, such as `"easter": "eggclip"` for a guide that already has long ears.
- `sheets` (optional, default `["hats.png"]`): accessory sheets read in order; together they hold the 16 accessories in `ACCESSORIES` order. `egg.png` always follows them.
- `collars` (optional): `{ "<occasion>": "#rrggbb" }` overrides the occasion's collar colour for this guide.

Accessory names, in sheet order: wreath, strawhat, beret, beanie, partyhat, lunarcap, heartclip, shamrockhat, bunnyears, witchhat, santahat, marigold, crescentclip, dreidelclip, cakehat, mortarboard; then eggclip from `egg.png`. Occasions are in `OCCASIONS` in `dress.py`.

Check a placement with `uv run design/mascot/outfits/dress.py --sheet /tmp/sheets <base>`, which writes a light and dark contact sheet.
