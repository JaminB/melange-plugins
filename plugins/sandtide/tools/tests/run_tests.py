#!/usr/bin/env python3
"""Run tools/tests/test_*.lua with lua54_cli (MELANGE_LUA, or a core worktree's x86-release build).

  python plugins/sandtide/tools/tests/run_tests.py
"""
from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

TESTS = Path(__file__).resolve().parent
PLUGIN = TESTS.parent.parent


def find_lua() -> Path | None:
    env = os.environ.get("MELANGE_LUA")
    cands = [Path(env)] if env else []
    base = PLUGIN.parent.parent.parent
    for wt in ("melange-wt-018", "melange"):
        cands.append(base / wt / "build" / "x86-release" / "lua54_cli.exe")
    return next((c for c in cands if c.is_file()), None)


def main() -> int:
    lua = find_lua()
    if lua is None:
        print("run_tests: lua54_cli not found; set MELANGE_LUA", file=sys.stderr)
        return 2
    failed = 0
    for f in sorted(TESTS.glob("test_*.lua")):
        r = subprocess.run([str(lua), str(f)], cwd=PLUGIN, capture_output=True, text=True)
        print(("ok   " if r.returncode == 0 else "FAIL ") + f.name)
        if r.returncode:
            failed += 1
            print((r.stdout + r.stderr).strip())
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
