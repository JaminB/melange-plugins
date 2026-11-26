#!/usr/bin/env python3
"""Draw the infinity sign of the Weapons tab's Ammo stepper (mod/textures/ui/infinity.png).

  python tools/make_infinity.py [--check]

The baked fonts have no glyph for it, and drawing it from line segments costs a dozen draw calls per cell, so it is
one small texture: a white lemniscate with a black outline, authored at 2x (96x40, drawn at 48x20 at scale 1) and
tinted by the stepper's text colour when drawn. `--check` compares the file on disk with a fresh render byte for
byte and exits 1 when they differ. Needs numpy and Pillow (12.x, like the other generators).
"""
from __future__ import annotations

import io
import sys
from pathlib import Path

import numpy as np
from PIL import Image

PLUGIN = Path(__file__).resolve().parent.parent
OUT = PLUGIN / "mod" / "textures" / "ui" / "infinity.png"
W, H = 96, 40
SS = 4                      # supersampling
STROKE = 2.6                # half the white line's width, in pixels of the 2x image
INK = 2.4                   # the black outline around it


def lemniscate(n: int = 720) -> np.ndarray:
    """Points of a lemniscate of Bernoulli filling the image with a margin for the stroke and the outline."""
    t = np.linspace(0.0, 2.0 * np.pi, n, endpoint=False)
    d = 1.0 + np.sin(t) ** 2
    x, y = np.cos(t) / d, np.sin(t) * np.cos(t) / d          # x in [-1, 1], y in [-0.354, 0.354]
    m = STROKE + INK + 1.0
    sx = (W / 2.0 - m)
    sy = (H / 2.0 - m) / 0.3536
    return np.stack([W / 2.0 + x * sx, H / 2.0 + y * sy], axis=1)


def distance(px: np.ndarray, py: np.ndarray, pts: np.ndarray) -> np.ndarray:
    """Distance from each pixel centre to the closed polyline."""
    a = pts
    b = np.roll(pts, -1, axis=0)
    best = np.full(px.shape, np.inf)
    for (ax, ay), (bx, by) in zip(a, b):
        dx, dy = bx - ax, by - ay
        ll = dx * dx + dy * dy
        u = np.clip(((px - ax) * dx + (py - ay) * dy) / (ll if ll > 0 else 1.0), 0.0, 1.0)
        best = np.minimum(best, np.hypot(px - (ax + u * dx), py - (ay + u * dy)))
    return best


def render() -> bytes:
    ys, xs = np.mgrid[0:H * SS, 0:W * SS]
    px, py = (xs + 0.5) / SS, (ys + 0.5) / SS
    d = distance(px, py, lemniscate(240))
    white = (d <= STROKE).astype(np.float64)
    ink = (d <= STROKE + INK).astype(np.float64)
    # box-filter down to the target size: coverage of the white line and of the whole shape
    def down(a):
        return a.reshape(H, SS, W, SS).mean(axis=(1, 3))
    cw, ca = down(white), down(ink)
    rgb = np.clip(cw / np.maximum(ca, 1e-6), 0.0, 1.0) * 255.0
    img = np.zeros((H, W, 4), dtype=np.uint8)
    img[..., 0] = img[..., 1] = img[..., 2] = np.round(rgb).astype(np.uint8)
    img[..., 3] = np.round(ca * 255.0).astype(np.uint8)
    buf = io.BytesIO()
    Image.fromarray(img, "RGBA").save(buf, format="PNG", optimize=False, compress_level=9)
    return buf.getvalue()


def main(argv: list[str]) -> int:
    data = render()
    if "--check" in argv:
        same = OUT.exists() and OUT.read_bytes() == data
        print(("ok   " if same else "DIFF ") + OUT.relative_to(PLUGIN).as_posix())
        return 0 if same else 1
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_bytes(data)
    print("wrote", OUT.relative_to(PLUGIN).as_posix(), len(data), "bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
