#!/usr/bin/env python3
"""Bake CHOAM's four fonts into bitmap atlases (holo-font-1 metrics, the format wum.draw.font reads).

  python tools/make_font.py [--check] [--emit-lua]

Faces (the 4-fonts-per-mod cap), all rendered at scale 2:
  mono     Recursive (MONO=1, CASL=1, weight 700) at 16, no outline: the command line a player types into
  body     Lilita One at 16 with a baked black outline (1 px at 1x): every table, label, ticker and axis
  tag      Lilita One at 22, no outline: ink on the yellow keycaps and the amber title tabs
  display  Lilita One at 30 with a baked black outline (2 px at 1x): headers, the big last price, toasts

Body and display are the game-style face: a white fill inside a black outline, so a tint colours the fill and the
outline stays black on the teal panels. Their digits all advance alike (tabular), so right-aligned columns of
prices line up. Mono and tag have no outline: a tint colours the whole glyph. Both fonts are SIL OFL 1.1, downloaded from the commit and sha256 pinned in
tools/fonts.lock.json (cached in tools/.cache, or CHOAM_FONT_CACHE). Glyphs a font lacks and the design needs (the
filled circle, box-drawing light lines, arrows on Lilita) are drawn from geometry here. Kerning is not extracted:
Pillow's basic layout reads only the legacy kern table, so the metrics carry an empty "kern".

Reserved Font Name: Lilita One's OFL.txt reserves "Lilita", and a baked bitmap atlas counts as a Modified Version, so
the baked assets are named "CHOAM Mono", "CHOAM Tag" and "CHOAM Display" in the metrics and the README; Recursive
declares no Reserved Font Name but is renamed the same way for uniformity. The original fonts are credited and every
OFL text ships in mod/fonts/OFL.txt.
"""
from __future__ import annotations

import functools
import hashlib
import json
import math
import os
import sys
import urllib.request
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, str(Path(__file__).resolve().parent))
import _art  # noqa: E402

LOCK = json.loads((_art.TOOLS / "fonts.lock.json").read_text(encoding="utf-8"))
CACHE = Path(os.environ.get("CHOAM_FONT_CACHE", _art.TOOLS / ".cache"))
SCALE = 2

# Recursive's variation axes, in the order Pillow reports them: Monospace, Casual, Weight, Slant, Cursive.
MONO_AXES = [1, 1, 700, 0, 0]
SANS_AXES = [0, 1, 800, 0, 0]   # the proportional fallback behind Lilita One

# (key, name in metrics, primary font key, axes, size at scale 1, outline at scale 1, monospaced)
FACES = [
    ("mono", "CHOAM Mono", "recursive", MONO_AXES, 16, 0, True),
    ("body", "CHOAM Body", "lilita", None, 16, 1, False),
    ("tag", "CHOAM Tag", "lilita", None, 22, 0, False),
    ("display", "CHOAM Display", "lilita", None, 30, 2, False),
]
# Extra advance per glyph of an outlined face, in outline widths: neighbours' outlines touch instead of merging.
TRACK = 0.5

PUNCT = [0x2013, 0x2014, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2026, 0x20AC, 0x2122, 0x00D7, 0x2212]
ARROWS = [0x2190, 0x2191, 0x2192, 0x2193]
SHAPES = [0x25B2, 0x25BC, 0x25CF, 0x25C6]
BOX = {0x2500: (1, 1, 0, 0), 0x2502: (0, 0, 1, 1), 0x250C: (0, 1, 0, 1), 0x2510: (1, 0, 0, 1), 0x2514: (0, 1, 1, 0),
       0x2518: (1, 0, 1, 0), 0x251C: (0, 1, 1, 1), 0x2524: (1, 0, 1, 1), 0x252C: (1, 1, 0, 1), 0x2534: (1, 1, 1, 0),
       0x253C: (1, 1, 1, 1)}   # light box-drawing: (left, right, up, down)
CODEPOINTS = (list(range(0x20, 0x7F)) + [c for c in range(0xA0, 0x100) if c != 0xAD] + list(range(0x100, 0x180)) +
              PUNCT + ARROWS + SHAPES + sorted(BOX))


def fetch(url: str, sha256: str, dest: Path) -> bytes:
    if dest.is_file():
        data = dest.read_bytes()
        if hashlib.sha256(data).hexdigest() == sha256:
            return data
    print(f"downloading {url}")
    with urllib.request.urlopen(url, timeout=60) as r:
        data = r.read()
    got = hashlib.sha256(data).hexdigest()
    if got != sha256:
        raise SystemExit(f"make_font: sha256 mismatch for {url}: got {got}, lock says {sha256}")
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_bytes(data)
    return data


@functools.lru_cache(maxsize=None)
def font_files() -> dict[str, dict]:
    out = {}
    for key, f in LOCK["fonts"].items():
        path = CACHE / f["file"].replace("[", "_").replace("]", "_")
        fetch(f["url"], f["sha256"], path)
        lic = fetch(f["license_url"], f["license_sha256"], CACHE / f["license_file"])
        out[key] = {"path": path, "family": f["family"], "license": lic.decode("utf-8-sig")}
    return out


def load(key: str, px: float, axes=None) -> ImageFont.FreeTypeFont:
    f = ImageFont.truetype(str(font_files()[key]["path"]), px, layout_engine=ImageFont.Layout.BASIC)
    if axes:
        f.set_variation_by_axes(list(axes))
    return f


def notdef_of(font):
    m = font.getmask("￿")
    return m.size, bytes(m)


def has_glyph(font, cp: int, notdef) -> bool:
    m = font.getmask(chr(cp))
    return (m.size, bytes(m)) != notdef


def cap_height(font) -> float:
    return -font.getbbox("H", anchor="ls")[1]


def render_glyph(font, ch: str, ow: int):
    """White fill, plus a black outline of `ow` px when ow > 0: (premultiplied rgba array | None, xoff, yoff, advance).
    With ow == 0 only the white fill is painted, so the edge pixels are white at the glyph's own alpha and a tint
    never meets a dark fringe."""
    l, t, r, b = font.getbbox(ch, anchor="ls", stroke_width=ow)
    w, h = max(r - l, 0), max(b - t, 0)
    if w == 0 or h == 0:
        return None, 0, 0, font.getlength(ch)
    w, h = w + 2, h + 2
    ox, oy = -l + 1, -t + 1
    fill = Image.new("L", (w, h), 0)
    ImageDraw.Draw(fill).text((ox, oy), ch, fill=255, font=font, anchor="ls")
    mf = np.asarray(fill, dtype=np.float32) / 255.0
    canvas = _art.new_canvas(w, h)
    if ow > 0:
        both = Image.new("L", (w, h), 0)
        ImageDraw.Draw(both).text((ox, oy), ch, fill=255, font=font, anchor="ls", stroke_width=ow, stroke_fill=255)
        ms = np.maximum(np.asarray(both, dtype=np.float32) / 255.0, mf)
        _art.over(canvas, _art.INK, ms)
    _art.over(canvas, _art.WHITE, mf)
    return canvas, l - 1, t - 1, font.getlength(ch)


# ---------------------------------------------------------------------------------------------------- geometry

def geom_shape(cp: int, X, Y, adv: float, top: float, desc: float, px: int):
    """The signed distance of a geometric glyph in pen coordinates (x right from the pen, y down from the baseline)."""
    cx, cy = adv / 2.0, -top / 2.0
    unit = min(adv, top)
    thick = max(2.0, round(px * 0.075))
    if cp in BOX:
        l, r, u, d = BOX[cp]
        h = thick / 2.0
        parts = []
        if l:
            parts.append(_art.rbox(X, Y, 0, cy - h, cx + h, cy + h, 0))
        if r:
            parts.append(_art.rbox(X, Y, cx - h, cy - h, adv, cy + h, 0))
        if u:
            parts.append(_art.rbox(X, Y, cx - h, -top, cx + h, cy + h, 0))
        if d:
            parts.append(_art.rbox(X, Y, cx - h, cy - h, cx + h, desc, 0))
        return _art.union(*parts)
    if cp == 0x25CF:
        return _art.circle(X, Y, cx, cy, unit * 0.38)
    if cp == 0x25C6:
        h = unit * 0.44
        return _art.poly(X, Y, [(cx, cy - h), (cx + h, cy), (cx, cy + h), (cx - h, cy)], 1.0)
    if cp in (0x25B2, 0x25BC):
        h = unit * 0.42
        s = 1.0 if cp == 0x25B2 else -1.0
        return _art.poly(X, Y, [(cx, cy - s * h * 0.95), (cx + h * 1.05, cy + s * h * 0.8),
                                (cx - h * 1.05, cy + s * h * 0.8)], 1.2)
    # arrows: a shaft and a head
    ll = unit * 0.40
    hs = unit * 0.24
    t2 = thick / 2.0
    if cp in (0x2190, 0x2192):
        s = 1.0 if cp == 0x2192 else -1.0
        shaft = _art.capsule(X, Y, (cx - s * ll, cy), (cx + s * ll, cy), t2)
        head = _art.polyline(X, Y, [(cx + s * (ll - hs), cy - hs), (cx + s * ll, cy), (cx + s * (ll - hs), cy + hs)], t2)
        return _art.union(shaft, head)
    s = 1.0 if cp == 0x2193 else -1.0
    shaft = _art.capsule(X, Y, (cx, cy - s * ll), (cx, cy + s * ll), t2)
    head = _art.polyline(X, Y, [(cx - hs, cy + s * (ll - hs)), (cx, cy + s * ll), (cx + hs, cy + s * (ll - hs))], t2)
    return _art.union(shaft, head)


def render_geom(cp: int, adv: float, top: int, desc: int, ow: int, px: int):
    pad = 3 + ow
    w = int(math.ceil(adv)) + 2 * pad
    h = top + desc + 2 * pad
    X, Y = _art.grid(w, h, pad, pad + top)
    d = geom_shape(cp, X, Y, adv, top, desc, px)
    canvas = _art.new_canvas(w, h)
    if ow > 0:
        _art.over(canvas, _art.INK, _art.cov(d - ow))
    _art.over(canvas, _art.WHITE, _art.cov(d))
    return canvas, -pad, -(pad + top), adv


# ---------------------------------------------------------------------------------------------------- baking

def bake(key: str, name: str, primary: str, axes, size: int, outline: int, mono: bool):
    px = size * SCALE
    ow = int(round(outline * SCALE))
    main = load(primary, px, axes)
    fall = None
    if not mono:
        # Recursive's proportional face fills what Lilita One lacks (Latin Extended-A, some punctuation), scaled to the
        # same cap height so mixed text keeps one line.
        fall = load("recursive", px, SANS_AXES)
        fall = load("recursive", px * cap_height(main) / cap_height(fall), SANS_AXES)
    nd_main = notdef_of(main)
    nd_fall = notdef_of(fall) if fall else None
    mono_adv = int(round(main.getlength("M"))) if mono else 0

    picked = []   # (cp, font | None); None = drawn from geometry
    for cp in CODEPOINTS:
        if cp in BOX or (mono and cp == 0x25CF):   # the circle is drawn here so it matches the box lines
            f = None
        elif has_glyph(main, cp, nd_main):
            f = main
        elif fall is not None and has_glyph(fall, cp, nd_fall):
            f = fall
        elif cp in ARROWS + SHAPES:
            f = None
        else:
            continue
        picked.append((cp, f))

    items = []   # (cp, canvas, xoff, yoff, adv)
    top = 0
    for cp, f in picked:
        if f is None:
            continue
        canvas, xo, yo, adv = render_glyph(f, chr(cp), ow)
        if mono:
            adv = mono_adv
        elif ow:
            adv = adv + ow * TRACK
        items.append((cp, canvas, xo, yo, adv))
        if 0x41 <= cp <= 0x5A or 0x30 <= cp <= 0x39:
            top = max(top, -yo)   # the tallest capital or digit, outline included
    if not mono:
        # tabular digits: every digit advances like the widest and sits centred in that advance
        wide = max(adv for cp, _, _, _, adv in items if 0x30 <= cp <= 0x39)
        items = [(cp, c, xo + (wide - adv) / 2.0, yo, wide) if 0x30 <= cp <= 0x39 else (cp, c, xo, yo, adv)
                 for cp, c, xo, yo, adv in items]
    _, d = main.getmetrics()
    ascent = int(top)
    descent = int(max(d, ow))
    for cp, f in picked:
        if f is not None:
            continue
        adv = mono_adv if mono else max(ascent * 0.9, 8.0)
        canvas, xo, yo, adv = render_geom(cp, adv, ascent - ow, descent, ow, px)
        items.append((cp, canvas, xo, yo, adv))
    items.sort(key=lambda it: it[0])

    gap = 2
    sizes = [(0, 0) if c is None else (c.shape[1], c.shape[0]) for _, c, *_ in items]
    best = None   # the narrowest-area packing within 2048x1024 (widths in steps of 128)
    for w in range(512, 2049, 128):
        p, hh = _art.shelf_pack(sizes, w, gap)
        hh = (hh + 3) // 4 * 4
        if hh <= 1024 and (best is None or w * hh < best[0] * best[2]):
            best = (w, p, hh)
    if best is None:
        raise SystemExit(f"make_font: {key} does not fit 2048x1024")
    width, pos, ah = best
    atlas = _art.new_canvas(width, ah)
    glyphs = {}
    for (cp, canvas, xo, yo, adv), (x, y), (w, h) in zip(items, pos, sizes):
        if canvas is not None:
            atlas[y:y + h, x:x + w] = canvas
        glyphs[str(cp)] = [x, y, w, h, int(round(xo)), int(yo), int(round(adv))]
    metrics = {
        "format": "holo-font-1", "name": name, "size": size, "scale": SCALE, "lineHeight": ascent + descent,
        "ascent": ascent, "outline": ow, "glyphs": glyphs, "kern": {},
    }
    return _art.png_bytes(_art.to_straight(atlas)), metrics, (width, ah)


@functools.lru_cache(maxsize=None)
def build():
    files: dict[str, bytes] = {}
    layout = {}
    for key, name, primary, axes, size, outline, mono in FACES:
        png, metrics, (w, h) = bake(key, name, primary, axes, size, outline, mono)
        files[f"mod/fonts/{key}.png"] = png
        text = json.dumps(metrics, separators=(",", ":"), ensure_ascii=True)
        text = text.replace('"glyphs":{', '"glyphs":{\n').replace('],"', '],\n"')  # one glyph per line: readable diffs
        files[f"mod/fonts/{key}.json"] = (text + "\n").encode("utf-8")
        layout[key] = {"png": f"fonts/{key}.png", "json": f"fonts/{key}.json", "size": size, "w": w, "h": h}
    files["mod/fonts/OFL.txt"] = font_notice().encode("utf-8")
    return files, layout


def font_notice() -> str:
    infos = font_files()
    parts = [
        "CHOAM ships bitmap atlases baked from these fonts and their glyph metrics. The atlases are named \"CHOAM Mono\"\n"
        "(from Recursive, Mono Casual at weight 700), \"CHOAM Body\", \"CHOAM Tag\" and \"CHOAM Display\" (from Lilita\n"
        "One, whose Reserved Font Name is \"Lilita\"). Recursive's proportional face supplies the few glyphs Lilita One lacks; the filled\n"
        "circle, box-drawing lines and arrows are drawn by the generator. Each font is licensed under the SIL Open Font\n"
        "License, Version 1.1; its notice and the licence text follow. The fonts are not sold on their own.\n"
    ]
    for key in ("recursive", "lilita"):
        i = infos[key]
        parts.append("=" * 78 + f"\n{i['family']}\n" + "=" * 78 + "\n" + i["license"].replace("\r\n", "\n").strip("\n") + "\n")
    return "\n".join(parts)


if __name__ == "__main__":
    sys.exit(_art.run_cli("make_font", build, sys.argv[1:]))
