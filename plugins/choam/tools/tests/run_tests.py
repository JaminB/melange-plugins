#!/usr/bin/env python3
"""Run CHOAM's tests: the generated-file checks, every tools/tests/test_*.lua with lua54_cli (MELANGE_LUA, or the core
worktree's x86-release build) and every tools/tests/test_*.py.

  python tools/tests/run_tests.py [name-substring ...]

Each Lua test runs in its own process with package.path set to tools/tests/?.lua and the working directory at the plugin
folder, and exits non-zero on failure. mod/client/init.lua and src/15_data.lua must be up to date first (the run checks
both).
"""
from __future__ import annotations

import subprocess
import sys
from pathlib import Path

TESTS = Path(__file__).resolve().parent
PLUGIN = TESTS.parent.parent
sys.path.insert(0, str(PLUGIN / "tools"))
import build_lua  # noqa: E402
import gen_data  # noqa: E402
import gen_macro_data  # noqa: E402


def main(argv) -> int:
    lua = build_lua.find_lua()
    if lua is None:
        print("run_tests: lua54_cli not found; set MELANGE_LUA or build it: "
              "cmake --build --preset x86-release --target lua54_cli (in the core worktree)", file=sys.stderr)
        return 2
    if gen_data.main(["--check"]) != 0:
        return 1
    if gen_macro_data.main(["--check"]) != 0:
        return 1
    if build_lua.main(["--check"]) != 0:
        return 1
    lua_tests = sorted(TESTS.glob("test_*.lua"))
    py_tests = sorted(TESTS.glob("test_*.py"))
    if argv:
        lua_tests = [f for f in lua_tests if any(a in f.name for a in argv)]
        py_tests = [f for f in py_tests if any(a in f.name for a in argv)]
    if not lua_tests and not py_tests:
        print("run_tests: no tests matched", file=sys.stderr)
        return 1
    prelude = "package.path = [[" + TESTS.as_posix() + "/?.lua]]"
    failed = 0
    jobs = [([str(lua), "-e", prelude, str(f)], f) for f in lua_tests]
    jobs += [([sys.executable, "-I", str(f)], f) for f in py_tests]
    for cmd, f in jobs:
        r = subprocess.run(cmd, cwd=PLUGIN, capture_output=True, text=True)
        out = (r.stdout + r.stderr).strip()
        print(("ok   " if r.returncode == 0 else "FAIL ") + f.name)
        if r.returncode != 0:
            failed += 1
            print("\n".join("     " + ln for ln in out.splitlines()))
        elif out:
            print("\n".join("     " + ln for ln in out.splitlines()[-3:]))
    print(f"run_tests: {len(jobs) - failed}/{len(jobs)} passed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
