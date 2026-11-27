#!/usr/bin/env python3
"""Draw CHOAM's panel atlas (mod/textures/ui/panels.png) and keycap atlas (keys.png).

  python tools/make_panels.py [--check] [--emit-lua]

Everything is authored at 2x (draw nine-slices with scale 0.5) in the cartoon style CHOAM shares with the game's
frontend: a black 4 px outline with a low-frequency wobble, a white 2 px rim on interactive pieces, a hard shadow
(+4,+6 px at 55% with a 1 px blur) baked into the margins and an 18 px panel radius. The fills are the teal family
of the game's frontend (tools/_art.py). Deterministic: seeded noise, fixed PNG settings. `--emit-lua` rewrites
src/55_atlas.lua.

panels.png: frame_title (the window: teal, with the blue title band built in), frame and frame_on (a panel inside
the window and the active one, with a cream rim), well, screen (the dark well charts sit in), tab, tab_on, pill,
pill_hover, pill_on (toggle chips), band (a table's section header), chip, toast, tape, scrollbar, scrollbar_thumb,
tooltip.
keys.png: a keycap in yellow, red, green and grey, each in the states normal, hover, press and off.
"""
from __future__ import annotations

import functools
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import _art as A  # noqa: E402

# Transparent margin round every shape (2x px): left/top hold the wobble and blur, right/bottom also the shadow offset.
PL, PT, PR, PB = 12, 12, 24, 28
SHADOW = (8, 12, 1.2, 0.55)  # dx, dy, blur sigma, alpha  (+4,+6 px at 55%, a hard edge, at 2x)
TITLE_BAND = 57              # the title band's height inside the frame's ink, 2x px
TITLE_LINE = 6               # the ink line under the band


def inked(W, H, box, radius, *, seed, wob=((2.4, 70.0),), ink=8, rim=4, rim_alpha=1.0, fill=(A.BG_TOP, A.BG),
          shadow=SHADOW, bevel=0, bevel_up=True, hi=A.TITLE_TOP, lo=A.INK, inset=0.0, rim_color=A.WHITE,
          ink_color=A.INK, band=None):
    """A rounded, wobbly, inked shape: `box` is the outer edge of the rim; ink and fill follow inwards. `band` =
    (height, top colour, bottom colour, line width) paints a title band across the top of the fill."""
    X, Y = A.grid(W, H)
    d = A.rbox(X, Y, *box, radius)
    for i, (amp, wl) in enumerate(wob):
        d = d + amp * A.value_noise((H, W), wl, seed * 7 + i)
    d_ink = d + rim
    d_fill = d + rim + ink
    c = A.new_canvas(W, H)
    if shadow:
        dx, dy, sigma, alpha = shadow
        A.over(c, A.INK, A.blur(A.shift(A.cov(d), dx, dy), sigma) * alpha)
    if rim_alpha > 0 and rim > 0:
        A.over(c, rim_color, A.cov(d) * rim_alpha)
    A.over(c, ink_color, A.cov(d_ink))
    grad = A.vgradient(H, W, fill[0], fill[1], box[1] + rim + ink, box[3] - rim - ink)
    cf = A.cov(d_fill)
    A.over(c, grad, cf)
    if band:
        bh, ctop, cbot, line = band
        y0 = box[1] + rim + ink
        yb = y0 + bh
        bg = A.vgradient(H, W, ctop, cbot, y0, yb)
        A.over(c, bg, cf * np.clip(0.5 - (Y - yb), 0.0, 1.0))
        A.over(c, ink_color, cf * A.cov(np.abs(Y - yb) - line / 2.0))
    if bevel:
        depth = -d_fill
        gy, gx = np.gradient(d_fill)
        n = np.maximum(np.hypot(gx, gy), 1e-6)
        facing = -(gx + gy) / n / np.sqrt(2.0)  # +1 where the outward normal points to the top left
        band_ = A.cov(np.abs(depth - bevel) - 1.0) * cf
        up = facing if bevel_up else -facing
        A.over(c, hi, band_ * A.smoothstep(0.15, 0.6, up) * 0.9)
        A.over(c, lo, band_ * A.smoothstep(0.15, 0.6, -up) * 0.9)
    if inset:
        outside = 1.0 - cf
        A.over(c, A.INK, A.blur(A.shift(outside, 3, 4), 3.0) * inset * cf)
    return c


def tab_shape(W, H, seed, fill, rim_alpha):
    """A tab: round on top, open at the bottom (the box runs past the canvas, so the lower corners are cut off)."""
    box = (6, 6, W - 6, H + 60)
    return inked(W, H, box, 22, seed=seed, wob=((1.2, 60.0),), ink=6, rim=4 if rim_alpha else 0, rim_alpha=rim_alpha,
                 fill=fill, shadow=None)


def tape_strip(W, H):
    """The ticker tape: a dark rounded strip with an ink outline and an amber hairline under its top edge."""
    X, Y = A.grid(W, H)
    c = A.new_canvas(W, H)
    d = A.rbox(X, Y, 4, 4, W - 4, H - 4, 14.0)
    A.over(c, A.INK, A.cov(d))
    grad = A.vgradient(H, W, A.WELL_LOW, A.WELL, 4 + 5, H - 4 - 5)
    A.over(c, grad, A.cov(d + 5.0))
    # a thin amber hairline under the top ink: the terminal's rule
    line = A.cov(np.abs(Y - 12.5) - 1.0) * A.cov(d + 7.0)
    A.over(c, A.AMBER, line * 0.5)
    return c


def vpill(W, H, seed, fill, ink, rim=0, shadow=None):
    """A vertical capsule filling the canvas minus 6 px of margin each side: the scrollbar's track and thumb."""
    return inked(W, H, (6, 6, W - 6, H - 6), (W - 12) / 2.0, seed=seed, wob=((0.5, 40.0),), ink=ink, rim=rim,
                 fill=fill, shadow=shadow)


def elements():
    """name -> (canvas, nine-slice insets (l, t, r, b), pad (l, t, r, b), extra fields)."""
    out = {}

    def add(name, canvas, nine, pad=(PL, PT, PR, PB), **extra):
        out[name] = (canvas, nine, pad, extra)

    def panel(name, bw, bh, radius, seed, top_extra=0, **kw):
        W, H = PL + bw + PR, PT + bh + PB
        c = inked(W, H, (PL, PT, PL + bw, PT + bh), radius, seed=seed, **kw)
        k = radius + 8
        add(name, c, (PL + k, PT + k + top_extra, PR + k, PB + k))
        return W, H

    # a panel inside the window: darker teal, no drop shadow (it sits in the window), a soft inner shadow
    panel("frame", 220, 220, 30, 1, rim=0, ink=7, wob=((1.6, 64.0),), fill=(A.PANEL_TOP, A.PANEL), shadow=None,
          inset=0.35)
    # the active panel: the same with a cream rim (the white rim of interactive pieces, warmed)
    panel("frame_on", 220, 220, 30, 1, rim=4, ink=7, wob=((1.6, 64.0),), fill=(A.PANEL_TOP, A.PANEL), shadow=None,
          inset=0.35, rim_color=(0xFE, 0xE1, 0x95))
    bar = 8 + TITLE_BAND + TITLE_LINE // 2
    panel("frame_title", 220, 240, 36, 2, top_extra=0, rim=0, ink=8, wob=((2.6, 74.0),),
          band=(TITLE_BAND, A.TITLE_TOP, A.TITLE, TITLE_LINE))
    out["frame_title"][3]["bar"] = bar
    # the title band sits inside the top inset: widen the top inset past the band
    cv, nine, pad, extra = out["frame_title"]
    out["frame_title"] = (cv, (nine[0], PT + bar + 6, nine[2], nine[3]), pad, extra)

    panel("tooltip", 200, 140, 24, 3, fill=((0x1B, 0x4A, 0x5E), (0x15, 0x3C, 0x4E)), rim=0, ink=6,
          shadow=(5, 8, 1.2, 0.5))
    panel("toast", 220, 120, 28, 4, fill=(A.TITLE_TOP, A.TITLE), rim=4, ink=8, bevel=14, hi=(0x4A, 0x86, 0x9A),
          lo=A.TITLE_DARK)

    # well: an inset command / input field, dark with an inner shadow and no drop shadow.
    pw = (6, 6, 6, 10)
    W, H = 180 + pw[0] + pw[2], 96 + pw[1] + pw[3]
    c = inked(W, H, (pw[0], pw[1], W - pw[2], H - pw[3]), 22, seed=30, wob=((1.2, 60.0),), rim=0, ink=6,
              fill=(A.WELL_LOW, A.WELL), shadow=None, inset=0.7)
    add("well", c, (pw[0] + 28, pw[1] + 28, pw[2] + 28, H - pw[1] - 30), pad=pw)

    # screen: the dark well a chart sits in, like the well with a wider radius and a deeper inner shadow.
    W, H = 200 + pw[0] + pw[2], 160 + pw[1] + pw[3]
    c = inked(W, H, (pw[0], pw[1], W - pw[2], H - pw[3]), 26, seed=34, wob=((1.4, 66.0),), rim=0, ink=6,
              fill=(A.WELL_LOW, A.WELL), shadow=None, inset=0.8)
    add("screen", c, (pw[0] + 34, pw[1] + 34, pw[2] + 34, pw[3] + 34), pad=pw)

    # tabs: normal is the frontend's button blue, on is amber with a white rim.
    for name, seed, fill, rim_a in (("tab", 31, (A.TITLE_TOP, A.TITLE), 0.0), ("tab_on", 32, (A.AMBER, A.AMBER_LOW), 1.0)):
        W, H = 160 + 12, 60 + 6
        add(name, tab_shape(W, H, seed, fill, rim_a), (40, 30, 40, H - 32), pad=(6, 6, 6, 0))

    # pills: the toggle chips of a view (range, style, tabs). A capsule with a 2 px ink line; on is the key yellow.
    pp = (4, 4, 4, 8)
    for name, seed, fill in (("pill", 35, (A.TITLE_TOP, A.TITLE)),
                             ("pill_hover", 35, ((0x2A, 0x8C, 0xB0), (0x0E, 0x6C, 0x8E))),
                             ("pill_on", 36, (A.mix(A.YELLOW, A.WHITE, 0.25), A.AMBER))):
        bw, bh = 96, 44
        W, H = pp[0] + bw + pp[2], pp[1] + bh + pp[3]
        c = inked(W, H, (pp[0], pp[1], pp[0] + bw, pp[1] + bh), bh / 2, seed=seed, wob=((0.6, 44.0),), ink=4, rim=0,
                  fill=fill, shadow=(0, 4, 0.6, 0.5), bevel=5, hi=A.mix(fill[0], A.WHITE, 0.45),
                  lo=A.mix(fill[1], A.INK, 0.35))
        mid = pp[1] + bh // 2
        add(name, c, (pp[0] + bh // 2 + 2, mid, pp[2] + bh // 2 + 2, H - mid - 2), pad=pp)

    # band: the header strip of a table section, a blue bar with rounded ends and a thin ink line.
    bp = (2, 2, 2, 2)
    bw, bh = 96, 40
    W, H = bp[0] + bw + bp[2], bp[1] + bh + bp[3]
    c = inked(W, H, (bp[0], bp[1], bp[0] + bw, bp[1] + bh), 12, seed=37, wob=((0.4, 40.0),), ink=3, rim=0,
              fill=(A.TITLE_TOP, A.TITLE), shadow=None)
    add("band", c, (bp[0] + 16, bp[1] + 16, bp[2] + 16, bp[3] + 16), pad=bp)

    # chip: the little "CHOAM" pill shown while the terminal is closed. Interactive, so it has the white rim.
    bw, bh = 128, 48
    W, H = PL + bw + PR, PT + bh + PB
    c = inked(W, H, (PL, PT, PL + bw, PT + bh), bh / 2, seed=33, wob=((1.0, 50.0),), ink=6, rim=4,
              fill=(A.BG_TOP, A.BG), bevel=6, hi=(0x4A, 0x92, 0xA6), lo=(0x0E, 0x30, 0x3C))
    mid = PT + bh // 2
    add("chip", c, (PL + bh // 2 + 4, mid, PR + bh // 2 + 4, H - mid - 2))

    # tape: the ticker strip.
    W, H = 72, 8 + 56
    add("tape", tape_strip(W, H), (24, 24, 24, 24), pad=(4, 4, 4, 4))

    # scrollbar: a thin vertical track and its thumb.
    W, H = 12 + 12, 64
    add("scrollbar", vpill(W, H, 40, (A.WELL_LOW, A.WELL), ink=4, shadow=None), (12, 14, 12, 14), pad=(6, 6, 6, 6))
    add("scrollbar_thumb", vpill(W, H, 41, ((0xFE, 0xE1, 0x95), A.AMBER), ink=4, rim=0, shadow=(2, 3, 1.0, 0.4)),
        (12, 14, 12, 14), pad=(6, 6, 6, 6))
    return out


# Keycaps ------------------------------------------------------------------------------------------------------------

KEY_COLORS = {"yellow": A.YELLOW, "red": A.CANCEL, "green": A.GO, "grey": A.GREY}
KEY_STATES = ("normal", "hover", "press", "off")
KEY_W, KEY_H = 96, 64
KPAD = (12, 12, 20, 24)


def keycap(base, state, seed):
    """One keycap at 2x: a rounded cap with a 2x bevel, an ink outline, a white rim on hover, flatter and darker when
    pressed, grey when off. Stretches horizontally (and a little vertically) as a nine-slice."""
    W, H = KPAD[0] + KEY_W + KPAD[2], KPAD[1] + KEY_H + KPAD[3]
    box = (KPAD[0], KPAD[1], KPAD[0] + KEY_W, KPAD[1] + KEY_H)
    sh = SHADOW
    kw = dict(wob=((1.3, 50.0),), ink=7, rim=0)
    if state == "normal":
        col = base
        fill = (A.mix(col, A.WHITE, 0.2), A.mix(col, A.INK, 0.08))
        kw.update(bevel=9, hi=A.mix(col, A.WHITE, 0.6), lo=A.mix(col, A.INK, 0.5))
    elif state == "hover":
        col = A.mix(base, A.WHITE, 0.14)
        fill = (A.mix(col, A.WHITE, 0.2), A.mix(col, A.INK, 0.05))
        kw.update(rim=4, bevel=8, hi=A.mix(col, A.WHITE, 0.6), lo=A.mix(col, A.INK, 0.45))
    elif state == "press":
        col = A.mix(base, A.INK, 0.18)
        fill = (A.mix(col, A.INK, 0.12), A.mix(col, A.WHITE, 0.05))
        sh = (3, 5, 1.0, 0.50)
        kw.update(bevel=8, bevel_up=False, hi=A.mix(col, A.WHITE, 0.35), lo=A.mix(col, A.INK, 0.55))
    else:
        col = A.mix(A.mix(base, A.GREY, 0.8), A.INK, 0.3)
        fill = (A.mix(col, A.WHITE, 0.08), A.mix(col, A.INK, 0.08))
        sh = (2, 4, 2.0, 0.30)
        kw.update(bevel=6, hi=A.mix(col, A.WHITE, 0.3), lo=A.mix(col, A.INK, 0.4))
    return inked(W, H, box, 18, seed=seed, fill=fill, shadow=sh, **kw)


def key_nine():
    W, H = KPAD[0] + KEY_W + KPAD[2], KPAD[1] + KEY_H + KPAD[3]
    mid = KPAD[1] + KEY_H // 2
    return (KPAD[0] + 26, mid, KPAD[2] + 26, H - mid - 2)


@functools.lru_cache(maxsize=None)
def build():
    # ---- panels
    els = elements()
    names = list(els)
    sizes = [(els[n][0].shape[1], els[n][0].shape[0]) for n in names]
    pos, height = A.shelf_pack(sizes, 1024, 2)
    height = (height + 3) // 4 * 4
    if height > 1024:
        raise SystemExit(f"make_panels: atlas needs {height} rows (limit 1024)")
    atlas = A.new_canvas(1024, height)
    rects = {}
    for n, (x, y), (w, h) in zip(names, pos, sizes):
        atlas[y:y + h, x:x + w] = els[n][0]
        _, (l, t, r, b), pad, extra = els[n]
        rect = {"x": x, "y": y, "w": w, "h": h, "l": l, "t": t, "r": r, "b": b,
                "pad": {"l": pad[0], "t": pad[1], "r": pad[2], "b": pad[3]}}
        rect.update(extra)
        rects[n] = rect
    panels = {"file": "textures/ui/panels.png", "w": 1024, "h": height, "rects": rects}

    # ---- keycaps: one row per colour, one column per state
    stride_x, stride_y = KPAD[0] + KEY_W + KPAD[2] + 2, KPAD[1] + KEY_H + KPAD[3] + 2
    kw, kh = stride_x * len(KEY_STATES), stride_y * len(KEY_COLORS)
    katlas = A.new_canvas(kw, kh)
    nine = key_nine()
    krects = {}
    for ci, (cname, base) in enumerate(KEY_COLORS.items()):
        krects[cname] = {}
        for si, state in enumerate(KEY_STATES):
            c = keycap(base, state, 100 + ci)
            x, y = si * stride_x, ci * stride_y
            katlas[y:y + c.shape[0], x:x + c.shape[1]] = c
            krects[cname][state] = {"x": x, "y": y, "w": c.shape[1], "h": c.shape[0], "l": nine[0], "t": nine[1],
                                    "r": nine[2], "b": nine[3],
                                    "pad": {"l": KPAD[0], "t": KPAD[1], "r": KPAD[2], "b": KPAD[3]}}
    keys = {"file": "textures/ui/keys.png", "w": kw, "h": kh, "colors": list(KEY_COLORS), "states": list(KEY_STATES),
            "rects": krects}
    files = {"mod/textures/ui/panels.png": A.png_bytes(A.to_straight(atlas)),
             "mod/textures/ui/keys.png": A.png_bytes(A.to_straight(katlas))}
    return files, panels, keys


if __name__ == "__main__":
    sys.exit(A.run_cli("make_panels", build, sys.argv[1:]))
