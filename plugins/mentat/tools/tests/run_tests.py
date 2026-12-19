#!/usr/bin/env python3
"""Run every tools/tests/test_*.py, and every test_*.lua with lua54_cli (MELANGE_LUA, or a core worktree's build).

  python tools/tests/run_tests.py [name-substring ...]

A test_sim_*.lua is run by Lua 5.0 too when MELANGE_LUA50 names an interpreter of the match VM's kind (5.0 with float numbers).

Each test runs in its own process at the plugin folder and exits non-zero on failure. The generated init.lua must be up
to date first.
"""
from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

TESTS = Path(__file__).resolve().parent
PLUGIN = TESTS.parent.parent
sys.path.insert(0, str(PLUGIN / "tools"))
import build_lua  # noqa: E402


def main(argv) -> int:
    lua = build_lua.find_lua()
    if lua is None:
        print("run_tests: lua54_cli not found; set MELANGE_LUA or build it: "
              "cmake --build --preset x86-release --target lua54_cli (in a core worktree)", file=sys.stderr)
        return 2
    if build_lua.main(["--check"]) != 0:
        return 1
    files = sorted([*TESTS.glob("test_*.lua"), *TESTS.glob("test_*.py")])
    if argv:
        files = [f for f in files if any(a in f.name for a in argv)]
    if not files:
        print("run_tests: no tests matched", file=sys.stderr)
        return 1
    prelude = "package.path = [[" + TESTS.as_posix() + "/?.lua]]"
    runs = [(f.name, [sys.executable, str(f)] if f.suffix == ".py" else [str(lua), "-e", prelude, str(f)]) for f in files]
    lua50 = os.environ.get("MELANGE_LUA50")
    if lua50:
        runs += [(f.name + " (Lua 5.0)", [lua50, str(f)]) for f in files if f.name.startswith("test_sim_") and f.suffix == ".lua"]
    failed = 0
    for name, cmd in runs:
        r = subprocess.run(cmd, cwd=PLUGIN, capture_output=True, text=True)
        out = (r.stdout + r.stderr).strip()
        print(("ok   " + name) if r.returncode == 0 else f"FAIL {name} (exit code {r.returncode})")
        if out:
            print("\n".join("     " + ln for ln in out.splitlines()[-30 if r.returncode else -3:]))
        failed += r.returncode != 0
    print(f"run_tests: {len(runs) - failed}/{len(runs)} passed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
