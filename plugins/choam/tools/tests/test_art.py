#!/usr/bin/env python3
"""Checks on CHOAM's generated art: limits from the design, metrics the core's parser accepts, determinism, the sounds'
levels, and that every generator's --check passes (the committed files are what the scripts produce).

  python -I tools/tests/test_art.py

Needs numpy and Pillow (like the generators); the fonts come from tools/.cache or are downloaded and sha256-checked.
"""
from __future__ import annotations

import io
import json
import math
import struct
import subprocess
import sys
import unittest
import wave
from pathlib import Path

TOOLS = Path(__file__).resolve().parent.parent
PLUGIN = TOOLS.parent
sys.path.insert(0, str(TOOLS))
import _art as A  # noqa: E402
import make_font  # noqa: E402
import make_icons  # noqa: E402
import make_panels  # noqa: E402
import make_sounds  # noqa: E402
import numpy as np  # noqa: E402
from PIL import Image  # noqa: E402

CONTRACT_PANELS = ["frame", "frame_on", "frame_title", "well", "screen", "tab", "tab_on", "pill", "pill_hover",
                   "pill_on", "band", "chip", "toast", "tape", "scrollbar", "scrollbar_thumb", "tooltip"]
CONTRACT_ICONS = ["up", "down", "flash", "search", "star", "close", "split1", "split2", "split4", "pin", "link", "news",
                  "warning", "crown"] + [f"spinner{i}" for i in range(1, 9)]
KEY_COLORS = ["yellow", "red", "green", "grey"]
KEY_STATES = ["normal", "hover", "press", "off"]
FONT_NAMES = {"mono": "CHOAM Mono", "body": "CHOAM Body", "tag": "CHOAM Tag", "display": "CHOAM Display"}
SIZE_BUDGET = int(1.5 * 1024 * 1024)


def decode(data):
    return Image.open(io.BytesIO(data)).convert("RGBA")


def disjoint(a, b):
    return (a["x"] + a["w"] <= b["x"] or b["x"] + b["w"] <= a["x"] or a["y"] + a["h"] <= b["y"] or
            b["y"] + b["h"] <= a["y"])


class Art(unittest.TestCase):
    def test_panel_atlas(self):
        files, layout, _ = make_panels.build()
        img = decode(files["mod/textures/ui/panels.png"])
        self.assertLessEqual(max(img.size), 2048)
        self.assertEqual((layout["w"], layout["h"]), img.size)
        for name in CONTRACT_PANELS:
            r = layout["rects"][name]
            self.assertLessEqual(r["x"] + r["w"], img.width, name)
            self.assertLessEqual(r["y"] + r["h"], img.height, name)
            self.assertLessEqual(r["l"] + r["r"], r["w"], name)
            self.assertLessEqual(r["t"] + r["b"], r["h"], name)
            self.assertIsNotNone(img.crop((r["x"], r["y"], r["x"] + r["w"], r["y"] + r["h"])).getchannel("A").getbbox(),
                                 name)
        rs = list(layout["rects"].values())
        for i, a in enumerate(rs):
            for b in rs[i + 1:]:
                self.assertTrue(disjoint(a, b))
        # the title band sits inside the fixed top inset of frame_title, and a frame's shadow margin holds its shadow
        ft = layout["rects"]["frame_title"]
        self.assertGreater(ft["t"], ft["bar"])
        # the window casts the hard shadow; a panel inside it has none (it sits in the window)
        sub = img.crop((ft["x"], ft["y"], ft["x"] + ft["w"], ft["y"] + ft["h"])).getchannel("A")
        self.assertGreater(sub.getpixel((ft["w"] - make_panels.PR + 5, ft["h"] // 2)), 100)   # shadow in the right margin
        f = layout["rects"]["frame"]
        sub = img.crop((f["x"], f["y"], f["x"] + f["w"], f["y"] + f["h"])).getchannel("A")
        self.assertEqual(sub.getpixel((f["w"] - make_panels.PR + 5, f["h"] // 2)), 0)
        self.assertEqual(sub.getpixel((f["w"] // 2, f["h"] // 2)), 255)
        # the look: the window is the frontend's teal (more blue and green than red), every piece has a black outline
        rgb = img.convert("RGB")
        r_, g_, b_ = rgb.getpixel((ft["x"] + ft["w"] // 2, ft["y"] + ft["h"] - 80))
        self.assertTrue(b_ > r_ * 2 and g_ > r_ * 2 and g_ > 60, f"window fill is teal: {(r_, g_, b_)}")
        for name in ("frame_title", "frame", "frame_on", "well", "screen", "pill", "pill_on", "band", "tape", "chip"):
            r = layout["rects"][name]
            row = [img.getpixel((r["x"] + x, r["y"] + r["h"] // 2)) for x in range(r["w"] // 2)]
            self.assertTrue(any(p[3] == 255 and max(p[:3]) < 12 for p in row), f"{name} has an ink outline")

    def test_key_atlas(self):
        files, _, keys = make_panels.build()
        img = decode(files["mod/textures/ui/keys.png"])
        self.assertLessEqual(max(img.size), 2048)
        self.assertEqual(keys["colors"], KEY_COLORS)
        self.assertEqual(keys["states"], KEY_STATES)
        seen = []
        for c in KEY_COLORS:
            for s in KEY_STATES:
                r = keys["rects"][c][s]
                self.assertLessEqual(r["x"] + r["w"], img.width)
                self.assertLessEqual(r["y"] + r["h"], img.height)
                self.assertLessEqual(r["l"] + r["r"], r["w"])
                self.assertLessEqual(r["t"] + r["b"], r["h"])
                seen.append(r)
        for i, a in enumerate(seen):
            for b in seen[i + 1:]:
                self.assertTrue(disjoint(a, b))
        # the four states of one colour differ from each other (hover has a white rim, off is grey)
        for c in KEY_COLORS:
            crops = []
            for s in KEY_STATES:
                r = keys["rects"][c][s]
                crops.append(img.crop((r["x"], r["y"], r["x"] + r["w"], r["y"] + r["h"])).tobytes())
            self.assertEqual(len(set(crops)), 4, c)

    def test_icon_atlas(self):
        files, icons, cursor = make_icons.build()
        img = decode(files["mod/textures/ui/icons.png"])
        self.assertLessEqual(max(img.size), 2048)
        self.assertEqual(icons["cell"], 72)   # 36 px at 1x
        for name in CONTRACT_ICONS:
            cells = icons["rects"][name]
            self.assertEqual(len(cells), 4, name)
            for c in cells:
                self.assertLessEqual(c["x"] + c["w"], img.width)
                self.assertLessEqual(c["y"] + c["h"], img.height)
                self.assertIsNotNone(img.crop((c["x"], c["y"], c["x"] + c["w"], c["y"] + c["h"])).getchannel("A").getbbox(),
                                     name)
            # a glyph never touches its cell border (outline, rim and shadow fit)
            c = cells[1]
            box = img.crop((c["x"], c["y"], c["x"] + c["w"], c["y"] + c["h"])).getchannel("A").point(
                lambda v: 255 if v > 8 else 0).getbbox()
            self.assertTrue(box[0] > 0 and box[1] > 0 and box[2] < c["w"] and box[3] < c["h"], f"{name} {box}")
        cur = decode(files["mod/textures/ui/cursor.png"])
        self.assertEqual(cur.size, (cursor["w"], cursor["h"]))
        self.assertGreater(cur.getpixel((cursor["hot"]["x"] + 4, cursor["hot"]["y"] + 8))[3], 0)

    def test_fonts(self):
        files, layout = make_font.build()
        self.assertEqual(sorted(layout), sorted(FONT_NAMES))   # exactly four: wum.draw.font allows 4 per mod
        for key, f in layout.items():
            img = decode(files[f"mod/fonts/{key}.png"])
            self.assertLessEqual(img.width, 2048)
            self.assertLessEqual(img.height, 2048)
            m = json.loads(files[f"mod/fonts/{key}.json"])
            self.assertEqual(m["format"], "holo-font-1")
            self.assertEqual(m["scale"], 2)
            self.assertEqual(m["name"], FONT_NAMES[key])
            self.assertEqual((f["w"], f["h"]), img.size)
            self.assertGreaterEqual(m["lineHeight"], m["ascent"])
            g = m["glyphs"]
            for cp in (32, 63, 65, 122, 0xE9, 0x17E, 0x2026, 0x2013, 0x2014, 0x2022, 0x2190, 0x2193, 0xB1, 0x25B2,
                       0x25BC, 0x25CF, 0x25C6, 0x2500, 0x2502, 0x253C):
                self.assertIn(str(cp), g, f"{key}: U+{cp:04X}")
            for k, v in g.items():
                x, y, w, h, xo, yo, adv = v
                self.assertTrue(x >= 0 and y >= 0 and x + w <= img.width and y + h <= img.height, f"{key} {k}")
                self.assertTrue(abs(xo) <= 8192 and abs(yo) <= 8192 and 0 <= adv <= 8192)
        # mono is monospaced: every glyph advances by the same amount
        m = json.loads(files["mod/fonts/mono.json"])
        self.assertEqual(len({v[6] for v in m["glyphs"].values()}), 1, "mono")
        self.assertEqual(m["outline"], 0)
        self.assertEqual(json.loads(files["mod/fonts/tag.json"])["outline"], 0)
        # the game-style faces carry a baked outline, and their digits are tabular (columns of prices line up)
        for key in ("body", "display"):
            m = json.loads(files[f"mod/fonts/{key}.json"])
            self.assertGreater(m["outline"], 0, key)
            self.assertEqual(len({m["glyphs"][str(cp)][6] for cp in range(0x30, 0x3A)}), 1, f"{key}: tabular digits")
        # nothing drawn is smaller than the body face's floor, and the body atlas is baked for that size
        self.assertGreaterEqual(json.loads(files["mod/fonts/body.json"])["size"], 13)

    def test_tintable_fonts_have_no_dark_fringe(self):
        """The outline-free faces are pure white at the glyph's own alpha, so a tint never meets a black edge."""
        files, _ = make_font.build()
        for key in ("mono", "tag"):
            a = np.asarray(decode(files[f"mod/fonts/{key}.png"]))
            worst = int(a[a[..., 3] > 0][:, 0].min())
            self.assertGreaterEqual(worst, 250, f"{key}: darkest visible pixel {worst}")
        for key in ("body", "display"):
            a = np.asarray(decode(files[f"mod/fonts/{key}.png"]))
            self.assertTrue(((a[..., 3] == 255) & (a[..., 0] < 8)).any(), f"{key} has its black outline")

    def test_sounds(self):
        files = make_sounds.build()
        self.assertEqual(sorted(files), ["mod/sounds/alert.wav", "mod/sounds/go.wav", "mod/sounds/key.wav"])
        for rel, data in files.items():
            self.assertLess(len(data), 2 * 1024 * 1024)
            with wave.open(io.BytesIO(data)) as w:
                self.assertEqual((w.getnchannels(), w.getsampwidth(), w.getframerate()), (1, 2, 44100), rel)
                n = w.getnframes()
                samples = struct.unpack(f"<{n}h", w.readframes(n))
            peak = max(abs(s) for s in samples) / 32767
            rms = math.sqrt(sum(s * s for s in samples) / n) / 32767
            self.assertLessEqual(peak, 10 ** (-5.5 / 20), rel)
            self.assertLessEqual(rms, 10 ** (-17.5 / 20), rel)
            self.assertLess(n / 44100, 0.6, rel)
            self.assertEqual(samples[0], 0)

    def test_total_size(self):
        total = 0
        for build in (make_panels.build, make_icons.build, make_font.build):
            total += sum(len(v) for v in build()[0].values())
        total += sum(len(v) for v in make_sounds.build().values())
        self.assertLess(total, SIZE_BUDGET, f"art is {total} bytes")
        on_disk = sum(p.stat().st_size for d in ("fonts", "textures", "sounds") for p in (PLUGIN / "mod" / d).rglob("*")
                      if p.is_file())
        self.assertLess(on_disk, SIZE_BUDGET)

    def test_deterministic(self):
        a = make_panels.elements()
        b = make_panels.elements()
        for name in a:
            self.assertTrue((a[name][0] == b[name][0]).all(), name)
        self.assertEqual(A.png_bytes(A.to_straight(make_icons.render("star", "hover"))),
                         A.png_bytes(A.to_straight(make_icons.render("star", "hover"))))
        self.assertEqual(make_sounds.build(), make_sounds.build())

    def test_lua_layout(self):
        _, panels, keys = make_panels.build()
        _, icons, cursor = make_icons.build()
        layout = {"panels": panels, "keys": keys, "icons": icons, "cursor": cursor, "fonts": make_font.build()[1]}
        text = A.render_lua(layout)
        self.assertEqual(text.count("\ndo\n"), 1)
        self.assertTrue(text.rstrip().endswith("end"))
        self.assertNotIn("\r", text)
        for name in CONTRACT_PANELS + CONTRACT_ICONS + KEY_COLORS + KEY_STATES:
            self.assertIn(f"{name} = ", text)

    def test_generators_check(self):
        """Every generator's --check passes: the files on disk are what the scripts produce."""
        for script in ("make_font.py", "make_panels.py", "make_icons.py", "make_sounds.py"):
            r = subprocess.run([sys.executable, "-I", str(TOOLS / script), "--check"], capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, f"{script} --check:\n{r.stdout}{r.stderr}")

    def test_notices(self):
        notice = (PLUGIN / "mod" / "fonts" / "OFL.txt").read_text(encoding="utf-8")
        for needle in ("Recursive", "Lilita One", "SIL OPEN FONT LICENSE Version 1.1", "CHOAM Display"):
            self.assertIn(needle, notice)


if __name__ == "__main__":
    unittest.main(verbosity=1)
