#!/usr/bin/env python3
"""Draw CHOAM's icon atlas (mod/textures/ui/icons.png) and the amber arrow cursor (cursor.png).

  python tools/make_icons.py [--check] [--emit-lua]

Every icon is a stack of signed-distance shapes with the inked-cartoon treatment (black outline, cream fill, a hard
shadow) and is drawn in four states: normal, hover (lighter, white rim), press (darker, 2 px down) and off (grey).
Cells are 72x72 at 2x (36x36 at 1x); the glyph itself stays within +-26 so the outline, rim and shadow fit.
"""
from __future__ import annotations

import functools
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import _art as A  # noqa: E402

CELL = 72
STRIDE = CELL + 2          # a 2 px transparent gap between cells
PER_ROW_ICONS = 3          # 3 icons x 4 states = 12 cells per row
STATES = ("normal", "hover", "press", "off")
INK_W = 5.0

COLORS = {
    "c": A.CREAM, "up": A.UP, "down": A.DOWN, "red": A.CANCEL, "amber": A.AMBER, "gold": A.YELLOW, "cyan": A.CYAN,
}


def L(d, key="c", ink=INK_W):
    return d, key, ink


def cut(d):
    return d, "k", 0.0


def ellipse_ring(X, Y, cx, cy, rx, ry, hw):
    u, v = (X - cx) / rx, (Y - cy) / ry
    k = np.maximum(np.hypot(u, v), 1e-6)
    grad = np.maximum(np.hypot(u / rx, v / ry) / k, 1e-6)  # |grad f| of f = |(u, v)| - 1: first-order distance
    return np.abs((k - 1.0) / grad) - hw


def link_ring(X, Y, cx, cy):
    u, v = A.rotated(X, Y, cx, cy, 45.0)
    d = A.rbox(u, v, cx - 14, cy - 8, cx + 14, cy + 8, 8)
    return np.abs(d + 3.0) - 3.0


def frame_ring(X, Y, x0, y0, x1, y1, r=4.0, hw=3.0):
    return np.abs(A.rbox(X, Y, x0, y0, x1, y1, r) + hw) - hw


def star_pts(n, r_out, r_in, cy=1.0):
    pts = []
    for i in range(n * 2):
        ang = np.radians(-90.0 + i * 180.0 / n)
        r = r_out if i % 2 == 0 else r_in
        pts.append((r * np.cos(ang), cy + r * np.sin(ang)))
    return pts


def icon_layers(name, X, Y):
    """The layers (sdf, colour key, outline width) of one icon, in painting order."""
    if name == "up":
        return [L(A.poly(X, Y, [(0, -15), (17, 13), (-17, 13)], 4.5), "up")]
    if name == "down":
        return [L(A.poly(X, Y, [(0, 15), (17, -13), (-17, -13)], 4.5), "down")]
    if name == "flash":
        return [L(A.poly(X, Y, [(4, -19), (-12, 3), (-2, 3), (-5, 19), (12, -4), (2, -4)], 2.5), "amber")]
    if name == "search":
        lens = A.ring(X, Y, -5, -5, 12.5, 3.2)
        handle = A.capsule(X, Y, (5, 5), (18, 18), 4.4)
        return [L(A.union(lens, handle), ink=4.0)]
    if name == "star":
        return [L(A.poly(X, Y, star_pts(5, 21, 9), 2.5), "gold")]
    if name == "close":
        return [L(A.union(A.capsule(X, Y, (-14, -14), (14, 14), 4.2), A.capsule(X, Y, (14, -14), (-14, 14), 4.2)))]
    if name in ("split1", "split2", "split4"):
        d = frame_ring(X, Y, -21, -17, 21, 17)
        if name in ("split2", "split4"):
            d = np.minimum(d, A.capsule(X, Y, (0, -16), (0, 16), 2.4))
        if name == "split4":
            d = np.minimum(d, A.capsule(X, Y, (-20, 0), (20, 0), 2.4))
        return [L(d, ink=4.0)]
    if name == "pin":
        head = A.circle(X, Y, 0, -8, 11.5)
        tip = A.poly(X, Y, [(-8.5, -3), (8.5, -3), (0, 20)], 2.0)
        return [L(A.union(head, tip), "red"), cut(A.circle(X, Y, 0, -8, 4.2))]
    if name == "link":
        return [L(link_ring(X, Y, -7.5, 7.5)), L(link_ring(X, Y, 7.5, -7.5))]
    if name == "news":
        lines = [A.capsule(X, Y, (3, -8), (14, -8), 1.6), A.capsule(X, Y, (3, -2), (14, -2), 1.6),
                 A.capsule(X, Y, (-14, 6), (14, 6), 1.6), A.capsule(X, Y, (-14, 12), (9, 12), 1.6)]
        return [L(A.rbox(X, Y, -21, -17, 21, 17, 5)), cut(A.rbox(X, Y, -14, -11, -4, -1, 1.5))] + [cut(d) for d in lines]
    if name == "warning":
        return [L(A.poly(X, Y, [(0, -16), (17, 12), (-17, 12)], 5.0), "amber"),
                cut(A.capsule(X, Y, (0, -6), (0, 2.5), 2.4)), cut(A.circle(X, Y, 0, 9.5, 2.7))]
    if name == "crown":
        c = A.poly(X, Y, [(-18, 14), (-20, -9), (-9, 2), (0, -14), (9, 2), (20, -9), (18, 14)], 3.5)
        return [L(c, "gold"), cut(A.capsule(X, Y, (-14, 9), (14, 9), 1.8))]
    if name.startswith("spinner"):
        n = int(name[7:]) - 1
        radii = (6.4, 6.0, 5.3, 4.6, 3.9, 3.3, 2.8, 2.4)
        d = None
        for i in range(8):
            ang = np.radians(i * 45.0 - 90.0)
            dot = A.circle(X, Y, 19 * np.cos(ang), 19 * np.sin(ang), radii[(n - i) % 8])
            d = dot if d is None else np.minimum(d, dot)
        return [L(d, ink=3.0)]
    raise KeyError(name)


NAMES = ["up", "down", "flash", "search", "star", "close", "split1", "split2", "split4", "pin", "link", "news",
         "warning", "crown"] + [f"spinner{i}" for i in range(1, 9)]


def state_color(key, state):
    if key == "k":
        return A.INK
    base = COLORS[key]
    if state == "hover":
        return A.mix(base, A.WHITE, 0.24)
    if state == "press":
        return A.mix(base, A.INK, 0.2)
    if state == "off":
        lum = (0.3 * base[0] + 0.59 * base[1] + 0.11 * base[2]) / 230.0
        return A.mix(A.TEXT_OFF, A.INK, float(np.clip(1.0 - lum, 0.0, 0.5)) * 0.5)
    return base


def render(name, state):
    oy = CELL / 2 + (2 if state == "press" else 0)
    X, Y = A.grid(CELL, CELL, CELL / 2, oy)
    layers = icon_layers(name, X, Y)
    sil = None
    for d, key, ink in layers:
        if key == "k":
            continue
        e = d - ink
        sil = e if sil is None else np.minimum(sil, e)
    c = A.new_canvas(CELL, CELL)
    shadow_a = {"press": 0.25, "off": 0.25}.get(state, 0.45)
    A.over(c, A.INK, A.blur(A.shift(A.cov(sil), 3, 4), 1.6) * shadow_a)
    if state == "hover":
        A.over(c, A.WHITE, A.cov(sil - 3.0))
    for d, key, ink in layers:
        if key == "k":
            A.over(c, A.INK, A.cov(d))
            continue
        if ink > 0:
            A.over(c, A.INK, A.cov(d - ink))
        col = state_color(key, state)
        grad = A.vgradient(CELL, CELL, A.mix(col, A.WHITE, 0.14), A.mix(col, A.INK, 0.12), 12, 60)
        A.over(c, grad, A.cov(d))
    return c


def cursor():
    S = 96
    X, Y = A.grid(S, S)
    k = 1.3
    ox, oy = 14.0, 14.0
    raw = [(0, 0), (0, 40), (10, 31), (17, 48), (26, 44), (19, 28), (32, 28)]
    pts = [(ox + k * x, oy + k * y) for x, y in raw]
    r, ink = 3.0, 7.0
    d = A.poly(X, Y, pts, r)
    c = A.new_canvas(S, S)
    A.over(c, A.INK, A.blur(A.shift(A.cov(d - ink), 4, 6), 2.5) * 0.45)
    A.over(c, A.WHITE, A.cov(d - ink - 2.5))
    A.over(c, A.INK, A.cov(d - ink))
    grad = A.vgradient(S, S, A.mix(A.YELLOW, A.WHITE, 0.25), A.mix(A.YELLOW, (0xB0, 0x78, 0x00), 0.25), oy, oy + k * 48)
    A.over(c, grad, A.cov(d))
    # hot spot: the outermost point of the white rim along the tip's bisector
    e1 = np.array(pts[1]) - np.array(pts[0])
    e2 = np.array(pts[6]) - np.array(pts[0])
    bis = e1 / np.linalg.norm(e1) + e2 / np.linalg.norm(e2)
    bis /= np.linalg.norm(bis)
    hot = np.array(pts[0]) - bis * (r + ink)
    return c, (int(round(hot[0])), int(round(hot[1])))


@functools.lru_cache(maxsize=None)
def build():
    cols = PER_ROW_ICONS * len(STATES)
    rows = -(-len(NAMES) // PER_ROW_ICONS)
    W, H = cols * STRIDE, rows * STRIDE
    atlas = A.new_canvas(W, H)
    rects = {}
    for i, name in enumerate(NAMES):
        row, col = divmod(i, PER_ROW_ICONS)
        cells = []
        for s, state in enumerate(STATES):
            x, y = (col * len(STATES) + s) * STRIDE, row * STRIDE
            atlas[y:y + CELL, x:x + CELL] = render(name, state)
            cells.append({"x": x, "y": y, "w": CELL, "h": CELL})
        rects[name] = cells
    if W > 1024 or H > 1024:
        raise SystemExit(f"make_icons: atlas {W}x{H} exceeds 1024")
    cur, hot = cursor()
    files = {"mod/textures/ui/icons.png": A.png_bytes(A.to_straight(atlas)),
             "mod/textures/ui/cursor.png": A.png_bytes(A.to_straight(cur))}
    icons = {"file": "textures/ui/icons.png", "w": W, "h": H, "cell": CELL, "states": list(STATES), "rects": rects}
    curl = {"file": "textures/ui/cursor.png", "w": 96, "h": 96, "hot": {"x": hot[0], "y": hot[1]}}
    return files, icons, curl


if __name__ == "__main__":
    sys.exit(A.run_cli("make_icons", build, sys.argv[1:]))
