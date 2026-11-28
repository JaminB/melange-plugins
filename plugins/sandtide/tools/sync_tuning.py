#!/usr/bin/env python3
"""Copy mod/sim/tuning.lua into mod/sim/main.lua, or check that main.lua's copy is current.

Sandtide's sim reads its match settings from mod/sim/tuning.lua when no Landsraad rules are active. Melange loads one
sim file only (spice.json entry.sim, sim/main.lua), and the sim VM has no require, dofile or loadstring, so main.lua
carries a verbatim copy of tuning.lua between two marker lines:

    -- >>> tuning.lua (...)
    local TUNING = (function()
    <tuning.lua, byte for byte>
    end)()
    -- <<< tuning.lua

    python sync_tuning.py                     write the copy into plugins/sandtide/mod/sim/main.lua
    python sync_tuning.py --check             exit 1 when main.lua's copy differs from tuning.lua (writes nothing)
    python sync_tuning.py --mod <dir> --tuning <file>
                                              install a test tuning into a mod folder (a game's Mods/sandtide): copy
                                              <file> to <dir>/sim/tuning.lua, then rewrite <dir>/sim/main.lua's copy.
                                              Do the same on every machine of an online match: the content hash covers
                                              both files.

The copy is written with LF line ends, UTF-8 without a BOM (Lua 5.0 refuses a BOM). Stdlib only.
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

PLUGIN = Path(__file__).resolve().parent.parent
BEGIN = "-- >>> tuning.lua"
OPEN = "local TUNING = (function()"
CLOSE = "end)()"
END = "-- <<< tuning.lua"


def read_text(path: Path) -> str:
    raw = path.read_bytes()
    if raw.startswith(b"\xef\xbb\xbf"):
        raise SystemExit(f"{path}: starts with a UTF-8 BOM, which Lua 5.0 refuses")
    return raw.decode("utf-8").replace("\r\n", "\n")


def check_tuning(text: str, path: Path) -> None:
    lines = text.split("\n")
    if any(l.startswith(BEGIN) or l.startswith(END) or l == CLOSE for l in lines):
        raise SystemExit(f"{path}: must not contain the marker lines")
    body = [l for l in lines if l.strip() and not l.lstrip().startswith("--")]
    if not body or not body[0].startswith("return {"):
        raise SystemExit(f"{path}: the first statement must be `return {{`")


def splice(main: str, tuning: str, path: Path) -> str:
    lines = main.split("\n")
    try:
        b = next(i for i, l in enumerate(lines) if l.startswith(BEGIN))
        e = next(i for i, l in enumerate(lines) if l.startswith(END) and i > b)
    except StopIteration:
        raise SystemExit(f"{path}: the '{BEGIN}' / '{END}' markers are missing")
    if lines[b + 1] != OPEN or lines[e - 1] != CLOSE:
        raise SystemExit(f"{path}: expected '{OPEN}' after the first marker and '{CLOSE}' before the last")
    body = tuning[:-1] if tuning.endswith("\n") else tuning
    return "\n".join(lines[: b + 2] + body.split("\n") + lines[e - 1 :])


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--check", action="store_true", help="compare only; exit 1 on a difference")
    ap.add_argument("--mod", type=Path, default=PLUGIN / "mod", help="the mod folder (default: this plugin's mod/)")
    ap.add_argument("--tuning", type=Path, help="install this file as <mod>/sim/tuning.lua first")
    a = ap.parse_args(argv)

    sim = a.mod / "sim"
    tuning_path, main_path = sim / "tuning.lua", sim / "main.lua"
    if a.tuning:
        if a.check:
            raise SystemExit("--check and --tuning do not go together")
        text = read_text(a.tuning)
        check_tuning(text, a.tuning)
        tuning_path.write_bytes(text.encode("utf-8"))
    tuning = read_text(tuning_path)
    check_tuning(tuning, tuning_path)
    old = read_text(main_path)
    new = splice(old, tuning, main_path)
    if a.check:
        if new != old:
            print(f"{main_path}: its tuning.lua copy differs from {tuning_path}; run sync_tuning.py", file=sys.stderr)
            return 1
        print(f"{main_path}: tuning.lua copy is current")
        return 0
    if new != old or main_path.read_bytes() != new.encode("utf-8"):
        main_path.write_bytes(new.encode("utf-8"))
        print(f"{main_path}: tuning.lua copied in")
    else:
        print(f"{main_path}: already current")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
