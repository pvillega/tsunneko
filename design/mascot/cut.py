"""Cut painted figures into trimmed transparent PNGs.

    python cut.py IMAGE COLS HEIGHT OUT [OUT ...]

IMAGE holds one figure per OUT on a transparent background, laid out in rows of COLS
(a single portrait is COLS=1 with one OUT). The figures are the largest opaque regions,
read left to right, then top to bottom. Each one keeps only its own pixels (dropping a
neighbour's ear or tail that strays into its box), loses the faint haze image models
leave around a figure, is trimmed, and is scaled to HEIGHT px tall (0 keeps the size).
Needs Pillow, NumPy and SciPy.
"""

import sys

import numpy as np
from PIL import Image
from scipy import ndimage as nd


def main(path, cols, height, outs):
    a = np.array(Image.open(path).convert("RGBA"))
    labels, n = nd.label(a[:, :, 3] > 150)
    sizes = np.bincount(labels.ravel())[1:]
    if n < len(outs):
        sys.exit(f"{path}: found {n} figures, need {len(outs)}")
    ids = list(np.argsort(sizes)[::-1][: len(outs)] + 1)
    boxes = nd.find_objects(labels)
    centre = {i: ((boxes[i - 1][0].start + boxes[i - 1][0].stop) / 2, (boxes[i - 1][1].start + boxes[i - 1][1].stop) / 2) for i in ids}
    ids.sort(key=lambda i: centre[i][0])
    rows = [sorted(ids[r : r + cols], key=lambda i: centre[i][1]) for r in range(0, len(ids), cols)]
    for i, out in zip([i for row in rows for i in row], outs):
        y, x = boxes[i - 1]
        if y.start == 0 or x.start == 0 or y.stop == a.shape[0] or x.stop == a.shape[1]:
            print(f"warning: {out} touches the image edge and may be clipped", file=sys.stderr)
        sl = np.s_[max(0, y.start - 4) : y.stop + 4, max(0, x.start - 4) : x.stop + 4]
        b = a[sl].copy()
        own = nd.binary_dilation(labels[sl] == i, iterations=3)
        alpha = np.clip((b[:, :, 3].astype(float) - 65) * 255 / 190, 0, 255)
        b[:, :, 3] = np.where(own, alpha, 0).astype(np.uint8)
        b[b[:, :, 3] == 0] = 0
        im = Image.fromarray(b)
        im = im.crop(im.getbbox())
        if height:
            im = im.resize((round(im.width * height / im.height), height), Image.LANCZOS)
        im.save(out, optimize=True)


if __name__ == "__main__":
    if len(sys.argv) < 5:
        sys.exit(__doc__)
    main(sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4:])
