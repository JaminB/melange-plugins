#!/usr/bin/env python3
"""Generate Sandtide's mode card, mod/textures/sandworms-card.png (384x192, under the 512x256 the rules registry allows).

A dusk sky over dunes, an hourglass in the middle with its upper bulb nearly empty and a heap of sand under it, and a
pale sand line across the dunes. Original art drawn by this script: no source images, nothing taken from the game, no
text. Seeded, so the output is deterministic. Needs numpy and Pillow.

    python make_card.py
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent))

OUT = Path(__file__).resolve().parent.parent / "mod" / "textures" / "sandworms-card.png"
W, H, K = 384, 192, 3     # drawn at K times the size, then reduced


def lerp(a, b, t):
    return a + (b - a) * t


def main():
    w, h = W * K, H * K
    t = np.linspace(0, 1, h)
    top, mid, low = np.array([30, 22, 48.]), np.array([196, 108, 64.]), np.array([240, 190, 120.])
    col = np.where((t < 0.55)[:, None], lerp(top, mid, (t / 0.55)[:, None]), lerp(mid, low, ((t - 0.55) / 0.45)[:, None]))
    img = np.repeat(col[:, None, :], w, axis=1)
    # dunes: three ridges, each lighter and nearer than the last
    xs = np.arange(w)[None, :] / w
    rows = (np.arange(h)[:, None] / h)
    for i, (base, amp, c) in enumerate(((0.62, 0.05, (150, 84, 66)), (0.72, 0.07, (190, 120, 74)),
                                         (0.84, 0.06, (222, 164, 98)))):
        ridge = base + amp * np.sin(xs * (5 + 2 * i) + i * 1.7) + 0.02 * np.sin(xs * 23 + i)
        img[(rows > ridge)] = np.array(c, dtype=float)
    im = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), "RGB").convert("RGBA")
    d = ImageDraw.Draw(im, "RGBA")
    cx, cy = w // 2, int(h * 0.46)
    gw, gh = int(h * 0.22), int(h * 0.34)
    glass = (255, 236, 200, 70)
    edge = (255, 240, 214, 230)
    upper = [(cx - gw, cy - gh), (cx + gw, cy - gh), (cx + 10, cy), (cx - 10, cy)]
    lower = [(cx - 10, cy), (cx + 10, cy), (cx + gw, cy + gh), (cx - gw, cy + gh)]
    d.polygon(upper, fill=glass)
    d.polygon(lower, fill=glass)
    sand = (244, 204, 130, 255)
    d.polygon([(cx - gw * 0.55, cy - gh * 0.25), (cx + gw * 0.55, cy - gh * 0.25), (cx + 6, cy - 4), (cx - 6, cy - 4)],
              fill=sand)
    d.polygon([(cx - gw * 0.9, cy + gh), (cx + gw * 0.9, cy + gh), (cx + gw * 0.25, cy + gh * 0.45),
               (cx - gw * 0.25, cy + gh * 0.45)], fill=sand)
    d.rectangle([cx - 2, cy - 4, cx + 2, cy + gh * 0.45], fill=sand)
    d.line(upper + [upper[0]], fill=edge, width=K * 2)
    d.line(lower + [lower[0]], fill=edge, width=K * 2)
    for yb in (cy - gh, cy + gh):
        d.rectangle([cx - gw - 12 * K, yb - 5 * K if yb < cy else yb, cx + gw + 12 * K,
                     yb if yb < cy else yb + 5 * K], fill=(92, 56, 40, 255))
    # the sand line
    ly = int(h * 0.78)
    d.line([(0, ly), (w, ly)], fill=(255, 226, 150, 150), width=K * 2)
    out = im.resize((W, H), Image.LANCZOS).convert("RGB")
    OUT.parent.mkdir(parents=True, exist_ok=True)
    out.save(OUT, optimize=True)
    print("wrote", OUT, out.size)


if __name__ == "__main__":
    main()
