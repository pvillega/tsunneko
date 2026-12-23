# /// script
# requires-python = ">=3.10"
# dependencies = ["pillow==11.3.0", "numpy==2.3.2", "scipy==1.16.1"]
# ///
"""Dresses base guides in the 16 shared occasions (docs/mascot-packs.md, "Shared occasions").

  uv run design/mascot/outfits/dress.py [--sheet DIR] [--only OCCASION,...] BASE_ID ...

For each base guide it reads the seven full-body poses (siblings/<base>.png and
expressions/<base>-<mood>.png; reference/cat.png and expressions/cat-<mood>.png for tsunneko),
recolours the collar, puts the occasion's accessory on the head, and writes
build/<base>-<occasion>/<mood>.png for idle and the six moods. export-app-art.sh <base>-<occasion>
turns those into the app's image sets. --sheet DIR also writes a light and dark contact sheet per
base guide (an occasion per row, idle then the moods) for review.

hats.png (the 16 accessories, in ACCESSORIES order) and egg.png (the egg clip) are the painter
output the first outfits used, so every outfit shares one set of accessories. placements/<base>.json
says where they go on each guide; see placements/README.md.
"""
import json
import sys
from pathlib import Path

import numpy as np
import scipy.ndimage as nd
from PIL import Image, ImageColor, ImageFilter

here = Path(__file__).resolve().parent
root = here.parent
MOODS = "idle smug pleased annoyed worried sleepy proud".split()
OCCASIONS = ("spring summer autumn winter newyear lunarnewyear valentine stpatrick easter halloween "
             "christmas diwali eid hanukkah birthday graduation").split()
COLLARS = ("ff76a4 02cabb d98a1d 88daff ffb619 e01b22 e12969 039a5e 5fe1ad ff7812 e31b33 e71395 "
           "008085 2055dd ff84bd 952041").split()
LUNAR_EDGE = (255, 183, 30)
ACCESSORIES = ("wreath strawhat beret beanie partyhat lunarcap heartclip shamrockhat bunnyears witchhat "
               "santahat marigold crescentclip dreidelclip cakehat mortarboard eggclip").split()
# Accessory width in px for a head 278 px wide (Kitsu's at 480 px tall), in ACCESSORIES order.
WIDTH = [197, 193, 144, 162, 108, 165, 94, 146, 132, 157, 153, 205, 100, 96, 140, 183, 89]
CLIPS = {"heartclip", "crescentclip", "dreidelclip", "eggclip"}


def placement(name):
    """Where an accessory's bottom centre sits from the top of the skull: dx, dy (same units as
    WIDTH, positive is down) and its tilt in degrees."""
    if name in ("wreath", "marigold"):
        return 0, 76, 4
    if name in CLIPS:
        return -64, 60, 14
    if name == "strawhat":
        return -17, 43, 1
    if name == "bunnyears":
        return 0, 22, 5
    if name in ("shamrockhat", "witchhat", "cakehat", "mortarboard"):
        return -18, 38, 9
    return -18, 30, 9


def spec_for(base):
    spec = json.loads((here / "placements" / f"{base}.json").read_text())
    assert spec["base"] == base, f"placements/{base}.json names {spec['base']}"
    return spec


def nudge(spec, accessory, mood):
    """Sum of the placement file's nudges that apply: by mood, by accessory ("clip" for every clip),
    or "accessory mood"."""
    total = np.zeros(2)
    keys = [mood, accessory, f"{accessory} {mood}"] + (["clip", f"clip {mood}"] if accessory in CLIPS else [])
    for key in keys:
        total += spec.get("nudge", {}).get(key, (0, 0))
    return total


def split(name):
    """Cuts a painter sheet into its separate objects, in reading order: rows top to bottom, each
    left to right. An object starts a new row when its vertical centre is below the bottom of
    every object in the current row, so a tall pompom or candle doesn't move it up a row."""
    im = Image.open(here / name).convert("RGBA")
    a = np.array(im)[:, :, 3]
    labels, _ = nd.label(a > 110)
    parts = []
    for i, (y, x) in enumerate(nd.find_objects(labels)):
        if x.stop - x.start < 50:
            continue
        box = (max(0, x.start - 5), max(0, y.start - 5), x.stop + 5, y.stop + 5)
        pic = im.crop(box)
        mask = Image.fromarray((labels == i + 1).astype("uint8") * 255).crop(box).filter(ImageFilter.MaxFilter(7))
        alpha = np.clip((np.array(pic.getchannel("A"), float) - 13) * 255 / 236, 0, 255).astype("uint8")
        pic.putalpha(Image.fromarray(np.minimum(np.array(mask), alpha)))
        parts.append(((y.start + y.stop) / 2, y.stop, x.start, pic.crop(pic.getbbox())))
    rows, bottom = [], -1
    for centre, stop, left, pic in sorted(parts, key=lambda p: p[0]):
        if centre >= bottom:
            rows.append([])
            bottom = stop
        rows[-1].append((left, pic))
        bottom = max(bottom, stop)
    return [pic for row in rows for _, pic in sorted(row, key=lambda p: p[0])]


def accessories_for(spec, cache={}):
    """The 16 occasion accessories from the base's sheets (default hats.png), then the egg clip."""
    sheets = tuple(spec.get("sheets", ["hats.png"])) + ("egg.png",)
    if sheets not in cache:
        cache[sheets] = [pic for sheet in sheets for pic in split(sheet)]
        assert len(cache[sheets]) == len(ACCESSORIES), f"{sheets} hold {len(cache[sheets])} accessories"
    return cache[sheets]


def load(base, mood):
    if base == "tsunneko":
        path = root / ("reference/cat.png" if mood == "idle" else f"expressions/cat-{mood}.png")
    else:
        path = root / (f"siblings/{base}.png" if mood == "idle" else f"expressions/{base}-{mood}.png")
    im = Image.open(path).convert("RGBA")
    im = im.crop(im.getbbox())
    return im.resize((round(im.width * 480 / im.height), 480), Image.Resampling.LANCZOS)


def head(pic, spec):
    """The head's width, and the top of the skull on the column where the accessory is centred.

    The head is the widest row in the top head.rows of the pose (default 60%). The skull starts at the first row whose
    opaque run through that column is at least head.skull × the head width, which skips ears,
    antennae, crests and spikes."""
    h = spec["head"]
    a = np.array(pic)[:, :, 3] > 128
    width, left, right = 0, 0, 0
    for row in a[: int(a.shape[0] * h.get("rows", 0.6))]:
        r = np.flatnonzero(row)
        if len(r) and r[-1] - r[0] + 1 > width:
            width, left, right = r[-1] - r[0] + 1, r[0], r[-1]
    x = round(left + h["across"] * (right - left))
    for y, row in enumerate(a):
        if not row[x]:
            continue
        gaps_left = np.flatnonzero(~row[:x])
        gaps_right = np.flatnonzero(~row[x:])
        run = (gaps_right[0] if len(gaps_right) else len(row) - x) + x - (gaps_left[-1] + 1 if len(gaps_left) else 0)
        if run >= h["skull"] * width:
            return width, x, y
    raise ValueError("no skull found")


def collar(pic, spec, idx):
    """Recolours the collar in the occasion's colour, keeping its shading. The collar is the
    pixels within collar.hue (degrees; lo > hi wraps through red), above collar.saturation and
    inside collar.band (fractions of the pose height)."""
    c = spec["collar"]
    h, s, v = np.array(pic.convert("HSV"), float).transpose(2, 0, 1)
    deg = h * 360 / 255
    lo, hi = c["hue"]
    m = (deg >= lo) & (deg <= hi) if lo <= hi else (deg >= lo) | (deg <= hi)
    y = np.indices(v.shape)[0] / v.shape[0]
    m &= (s > c["saturation"]) & (y >= c["band"][0]) & (y <= c["band"][1]) & (np.array(pic)[:, :, 3] > 200)
    # Keep the collar's pieces: wide, flat and not tiny, which drops eyes of the same colour.
    lab, n = nd.label(m)
    boxes = nd.find_objects(lab)
    flat = [i + 1 for i, (ys, xs) in enumerate(boxes) if xs.stop - xs.start >= c.get("flat", 1.4) * (ys.stop - ys.start)]
    sizes = nd.sum(np.ones_like(lab), lab, flat) if flat else []
    keep = [i for i, size in zip(flat, sizes) if size >= max(c.get("min", 30), max(sizes) * 0.15)]
    if keep:
        # Short end pieces beside the tag sit at the same height as the flat ones.
        top = min(boxes[i - 1][0].start for i in keep) - 4
        bottom = max(boxes[i - 1][0].stop for i in keep) + 4
        keep += [i + 1 for i, (ys, _) in enumerate(boxes)
                 if i + 1 not in keep and top <= (ys.start + ys.stop) / 2 <= bottom and (lab == i + 1).sum() >= 20]
        m = np.isin(lab, keep)
    else:
        m = np.zeros_like(m)
    m = nd.binary_fill_holes(nd.binary_closing(m, iterations=2))
    w = nd.gaussian_filter(nd.maximum_filter(m, 3).astype(float), 0.85)[:, :, None]
    value = v[:, :, None] / (np.percentile(v[m], 70) if m.any() else 255)
    colour = spec.get("collars", {}).get(OCCASIONS[idx], "#" + COLLARS[idx])
    rgb = np.array(ImageColor.getrgb(colour), float) * value + np.maximum(value - 1, 0) * 120
    if OCCASIONS[idx] == "lunarnewyear":
        edge = nd.gaussian_filter((nd.distance_transform_edt(m) < 3).astype(float), 0.8)[:, :, None]
        rgb = rgb * (1 - edge) + edge * np.array(LUNAR_EDGE) * value
    out = np.array(pic)
    out[:, :, :3] = np.clip(out[:, :, :3] * (1 - w) + rgb * w, 0, 255)
    return Image.fromarray(out)


def dress(pic, spec, idx, mood):
    occasion = OCCASIONS[idx]
    name = spec.get("accessories", {}).get(occasion, ACCESSORIES[idx])
    k = ACCESSORIES.index(name)
    width, x, y = head(pic, spec)
    f = width / 278 * spec["head"].get("scale", 1)
    dx, dy, ang = placement(name)
    ndx, ndy = nudge(spec, name, mood)
    if name in CLIPS and spec["head"].get("clipSide") == "right":
        dx, ang = -dx, -ang
    hat = accessories_for(spec)[k]
    hw = round(WIDTH[k] * f * spec.get("size", {}).get(name, 1))
    hat = hat.resize((hw, round(hw * hat.height / hat.width)), Image.Resampling.LANCZOS)
    hat = hat.rotate(ang, Image.Resampling.BICUBIC, expand=True)
    pad = 300
    out = Image.new("RGBA", (pic.width + 2 * pad, pic.height + 2 * pad))
    out.alpha_composite(collar(pic, spec, idx), (pad, pad))
    px = pad + x + round((dx + ndx) * f) - hat.width // 2
    py = pad + y + round((dy + ndy) * f) - hat.height
    # Contact shadow: the accessory's shape, a little lower and blurred, darkens the head under it.
    shadow = Image.new("L", out.size)
    shadow.paste(hat.getchannel("A"), (px, py + 5))
    shadow = shadow.filter(ImageFilter.GaussianBlur(5))
    alpha = out.getchannel("A")
    out = Image.composite(Image.new("RGBA", out.size, "#331130"), out, shadow.point(lambda a: a * 0.34))
    out.putalpha(alpha)
    out.alpha_composite(hat, (px, py))
    return out.crop(out.getbbox())


def sheet(rows, path):
    cell = 120
    im = Image.new("RGB", (cell * 7 * 2, cell * len(rows)), "white")
    im.paste("#22222a", (cell * 7, 0, cell * 14, cell * len(rows)))
    for r, row in enumerate(rows):
        for c, sprite in enumerate(row):
            s = sprite.copy()
            s.thumbnail((cell - 12, cell - 12), Image.Resampling.LANCZOS)
            for z in (0, cell * 7):
                im.paste(s, (z + cell * c + (cell - s.width) // 2, cell * r + cell - 6 - s.height), s)
    im.save(path)


def main(argv):
    sheet_dir, only = None, OCCASIONS
    while argv[:1] and argv[0].startswith("--"):
        if argv[0] == "--sheet":
            sheet_dir = Path(argv[1])
            sheet_dir.mkdir(parents=True, exist_ok=True)
        elif argv[0] == "--only":
            only = argv[1].split(",")
            assert set(only) <= set(OCCASIONS), only
        else:
            sys.exit(__doc__)
        argv = argv[2:]
    if not argv:
        sys.exit(__doc__)
    for base in argv:
        spec = spec_for(base)
        poses = [load(base, m) for m in MOODS]
        rows = []
        for idx, occasion in enumerate(OCCASIONS):
            if occasion not in only:
                continue
            folder = here / "build" / f"{base}-{occasion}"
            folder.mkdir(parents=True, exist_ok=True)
            row = [dress(pose, spec, idx, mood) for mood, pose in zip(MOODS, poses)]
            for mood, sprite in zip(MOODS, row):
                sprite.save(folder / f"{mood}.png")
            rows.append(row)
        if sheet_dir:
            sheet(rows, sheet_dir / f"{base}.png")
        print(base, flush=True)


if __name__ == "__main__":
    main(sys.argv[1:])
