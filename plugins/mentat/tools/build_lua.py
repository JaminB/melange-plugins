#!/usr/bin/env python3
"""Join Mentat's Lua into mod/client/init.lua: src/00_header.lua, the data files (mod/client/levels.lua,
personas.lua, arsenal.lua and taunts.lua, as LEVELS_DATA, PERSONAS_DATA, ARSENAL_DATA and TAUNTS_DATA), then the other src/NN_name.lua fragments in
name order.

  python tools/build_lua.py            write mod/client/init.lua
  python tools/build_lua.py --check    fail if the committed file differs from a fresh build (byte compare)

It also lints: no BOM, LF only, fewer than 190 top-level locals (Lua's limit is 200 and the game loads the entry as one
chunk), and a syntax check when lua54_cli is found (MELANGE_LUA, or a core worktree's build next to this repo).
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path

PLUGIN = Path(__file__).resolve().parent.parent
SRC = PLUGIN / "src"
CLIENT = PLUGIN / "mod" / "client"
OUT = CLIENT / "init.lua"
DATA = [("LEVELS_DATA", CLIENT / "levels.lua"), ("PERSONAS_DATA", CLIENT / "personas.lua"),
        ("ARSENAL_DATA", CLIENT / "arsenal.lua"), ("TAUNTS_DATA", CLIENT / "taunts.lua")]
HEADER = "00_header.lua"
FRAGMENT_RE = re.compile(r"^\d\d_[a-z0-9_]+\.lua$")
MAX_TOP_LOCALS = 190


def find_lua() -> Path | None:
    env = os.environ.get("MELANGE_LUA")
    if env and Path(env).is_file():
        return Path(env)
    # plugins/mentat -> repo root -> its parent (the folder that also holds the core worktrees)
    base = PLUGIN.parent.parent.parent
    found = [p for pat in ("melange*", "WUMFix") for p in base.glob(f"{pat}/build/*/lua54_cli.exe")]
    return max(found, key=lambda p: p.stat().st_mtime, default=None)


def read_lua(p: Path) -> str:
    raw = p.read_bytes()
    if raw.startswith(b"\xef\xbb\xbf"):
        raise SystemExit(f"build_lua: {p.name} has a BOM")
    if b"\r" in raw:
        raise SystemExit(f"build_lua: {p.name} has CR characters (use LF)")
    text = raw.decode("utf-8")
    return text if text.endswith("\n") else text + "\n"


def build() -> str:
    files = sorted(SRC.glob("*.lua"))
    bad = [p.name for p in files if not FRAGMENT_RE.match(p.name)]
    if bad:
        raise SystemExit(f"build_lua: fragment names must look like 10_name.lua: {', '.join(bad)}")
    if not files or files[0].name != HEADER:
        raise SystemExit(f"build_lua: src/{HEADER} must be the first fragment")
    parts = [f"-- ==== src/{HEADER} ====\n" + read_lua(files[0])]
    for name, p in DATA:
        parts.append(f"-- ==== mod/client/{p.name} ====\nlocal {name} = (function()\n{read_lua(p)}end)()\n")
    parts += [f"-- ==== src/{p.name} ====\n" + read_lua(p) for p in files[1:]]
    return "\n".join(parts)


def top_level_locals(text: str) -> int:
    """The names declared by 'local' statements in column 0."""
    count = 0
    for m in re.finditer(r"^local\s+(function\s+)?([^=\n]*)", text, re.M):
        count += 1 if m.group(1) else len([n for n in m.group(2).split(",") if n.strip()])
    return count


def lint(text: str, lua: Path | None) -> list[str]:
    errors = []
    n = top_level_locals(text)
    if n >= MAX_TOP_LOCALS:
        errors.append(f"{n} top-level locals (limit {MAX_TOP_LOCALS})")
    if lua:
        chunk = "assert(load(io.read('a'), '=init.lua', 't'))"
        r = subprocess.run([str(lua), "-e", chunk], input=text.encode("utf-8"), capture_output=True)
        if r.returncode != 0:
            errors.append("syntax: " + (r.stderr or r.stdout).decode("utf-8", "replace").strip())
    return errors


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--check", action="store_true", help="fail if mod/client/init.lua is not up to date")
    args = ap.parse_args(argv)

    text = build()
    data = text.encode("utf-8")
    lua = find_lua()
    if lua is None:
        print("build_lua: lua54_cli not found (set MELANGE_LUA); skipping the syntax check", file=sys.stderr)
    errors = lint(text, lua)
    if errors:
        print("build_lua: " + "; ".join(errors), file=sys.stderr)
        return 1
    if args.check:
        if not OUT.is_file() or OUT.read_bytes() != data:
            print("build_lua: mod/client/init.lua is out of date; run tools/build_lua.py", file=sys.stderr)
            return 1
        print(f"build_lua: ok ({top_level_locals(text)} top-level locals)")
        return 0
    OUT.write_bytes(data)
    print(f"build_lua: wrote {OUT.relative_to(PLUGIN)} ({len(data)} bytes, {top_level_locals(text)} top-level locals)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
