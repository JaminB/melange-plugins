#!/usr/bin/env python3
"""Bake Sandtide's HUD display font into an outlined bitmap atlas (holo-font-1 metrics, wum.draw.font).

  python tools/make_font.py [--check]

The face is Lilita One (SIL OFL 1.1), from the google/fonts commit and sha256 pinned in tools/fonts.lock.json (the same
pin Holo uses), cached in tools/.cache or SANDTIDE_FONT_CACHE. Only printable ASCII is baked: the HUD's text is the clock
digits, the team pills, the banners and the break-out hints, all in English. The atlas is white fill with a black outline
baked in, drawn at scale 2; wum.draw.hudText tints the fill. One atlas is written: display (28 px, outline 3).

Reserved Font Name: Lilita One's OFL.txt reserves "Lilita", and a baked bitmap atlas counts as a Modified Version, so the
baked asset is named "Sandtide Display" in the metrics and the README; the original font is credited and its OFL text
ships in mod/fonts/OFL.txt. Kerning (GPOS) is not extracted: the metrics carry an empty "kern".

The output is deterministic (no metadata, fixed compression); --check compares with the files on disk.
"""
from __future__ import annotations

import hashlib
import io
import json
import os
import sys
import urllib.request
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

TOOLS = Path(__file__).resolve().parent
PLUGIN = TOOLS.parent
LOCK = json.loads((TOOLS / "fonts.lock.json").read_text(encoding="utf-8"))
CACHE = Path(os.environ.get("SANDTIDE_FONT_CACHE", TOOLS / ".cache"))
SCALE = 2
# (key, name in the metrics, lock key, size at scale 1, outline at scale 1)
FACES = [("display", "Sandtide Display", "lilita", 28, 3)]
CODEPOINTS = list(range(0x20, 0x7F))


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


def font_file(key: str) -> dict:
    f = LOCK["fonts"][key]
    path = CACHE / f["file"]
    fetch(f["url"], f["sha256"], path)
    lic = fetch(f["license_url"], f["license_sha256"], CACHE / f["license_file"])
    return {"path": path, "family": f["family"], "license": lic.decode("utf-8-sig")}


def png_bytes(arr: np.ndarray) -> bytes:
    buf = io.BytesIO()
    Image.fromarray(np.ascontiguousarray(arr, dtype=np.uint8), "RGBA").save(buf, format="PNG", optimize=False, compress_level=9)
    return buf.getvalue()


def shelf_pack(sizes, width, gap):
    """Rectangles on shelves, tallest first. Returns the positions in input order and the used height."""
    order = sorted(range(len(sizes)), key=lambda i: (-sizes[i][1], i))
    pos = [(0, 0)] * len(sizes)
    x = y = shelf_h = 0
    for i in order:
        w, h = sizes[i]
        if x + w > width:
            x, y, shelf_h = 0, y + shelf_h + gap, 0
        pos[i] = (x, y)
        x += w + gap
        shelf_h = max(shelf_h, h)
    return pos, y + shelf_h


def render_glyph(font, ch: str, ow: int):
    """White fill on a black outline of `ow` px: (straight uint8 rgba | None, xoff, yoff, advance)."""
    l, t, r, b = font.getbbox(ch, anchor="ls", stroke_width=ow)
    w, h = max(r - l, 0), max(b - t, 0)
    if w == 0 or h == 0:
        return None, 0, 0, font.getlength(ch)
    w, h = w + 2, h + 2
    ox, oy = -l + 1, -t + 1
    fill = Image.new("L", (w, h), 0)
    ImageDraw.Draw(fill).text((ox, oy), ch, fill=255, font=font, anchor="ls")
    both = Image.new("L", (w, h), 0)
    ImageDraw.Draw(both).text((ox, oy), ch, fill=255, font=font, anchor="ls", stroke_width=ow, stroke_fill=255)
    mf = np.asarray(fill, dtype=np.float32) / 255.0
    ms = np.maximum(np.asarray(both, dtype=np.float32) / 255.0, mf)
    out = np.zeros((h, w, 4), dtype=np.float32)
    out[..., 0] = out[..., 1] = out[..., 2] = np.where(ms > 1e-6, mf / np.maximum(ms, 1e-6), 0.0)   # white over black
    out[..., 3] = ms
    return np.rint(np.clip(out, 0, 1) * 255.0).astype(np.uint8), l - 1, t - 1, font.getlength(ch)


def bake(name: str, lock_key: str, size: int, outline: int):
    info = font_file(lock_key)
    font = ImageFont.truetype(str(info["path"]), size * SCALE, layout_engine=ImageFont.Layout.BASIC)
    ow = outline * SCALE
    items = [(cp, *render_glyph(font, chr(cp), ow)) for cp in CODEPOINTS]
    sizes = [(0, 0) if c is None else (c.shape[1], c.shape[0]) for _, c, *_ in items]
    best = None
    for w in range(256, 2049, 64):
        p, hh = shelf_pack(sizes, w, 2)
        hh = (hh + 3) // 4 * 4
        if hh <= 1024 and (best is None or w * hh < best[0] * best[2]):
            best = (w, p, hh)
    width, pos, ah = best
    atlas = np.zeros((ah, width, 4), dtype=np.uint8)
    glyphs, top = {}, 0
    for (cp, canvas, xo, yo, adv), (x, y), (w, h) in zip(items, pos, sizes):
        if canvas is not None:
            atlas[y:y + h, x:x + w] = canvas
        glyphs[str(cp)] = [x, y, w, h, int(xo), int(yo), int(round(adv))]
        if 0x41 <= cp <= 0x5A or 0x30 <= cp <= 0x39:
            top = max(top, -yo)
    _, d = font.getmetrics()
    ascent, descent = int(top), int(max(d, ow))
    metrics = {"format": "holo-font-1", "name": name, "size": size, "scale": SCALE, "lineHeight": ascent + descent,
               "ascent": ascent, "outline": ow, "glyphs": glyphs, "kern": {}}
    return png_bytes(atlas), metrics, info


def build() -> dict[str, bytes]:
    files: dict[str, bytes] = {}
    notice = [
        "Sandtide ships a bitmap atlas baked from this font (white fill, black outline) and its glyph metrics. The atlas is\n"
        "named \"Sandtide Display\" (from Lilita One, whose Reserved Font Name is \"Lilita\"). The font is licensed under the\n"
        "SIL Open Font License, Version 1.1; its notice and the licence text follow. The font is not sold on its own.\n"
    ]
    for key, name, lock_key, size, outline in FACES:
        png, metrics, info = bake(name, lock_key, size, outline)
        files[f"mod/fonts/{key}.png"] = png
        text = json.dumps(metrics, separators=(",", ":"), ensure_ascii=True)
        text = text.replace('"glyphs":{', '"glyphs":{\n').replace('],"', '],\n"')   # one glyph per line: readable diffs
        files[f"mod/fonts/{key}.json"] = (text + "\n").encode("utf-8")
        notice.append("=" * 78 + f"\n{info['family']}\n" + "=" * 78 + "\n" + info["license"].replace("\r\n", "\n").strip("\n") + "\n")
    files["mod/fonts/OFL.txt"] = "\n".join(notice).encode("utf-8")
    return files


def main(argv: list[str]) -> int:
    check = "--check" in argv
    bad = 0
    for rel, data in build().items():
        path = PLUGIN / rel
        if check:
            if not path.is_file() or path.read_bytes() != data:
                print(f"make_font: {rel} differs from the generator's output")
                bad += 1
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            if not path.is_file() or path.read_bytes() != data:
                path.write_bytes(data)
                print(f"wrote {rel} ({len(data)} bytes)")
    if check and not bad:
        print("make_font: up to date")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
