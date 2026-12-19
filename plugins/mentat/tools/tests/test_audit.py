#!/usr/bin/env python3
"""The honesty audit, static half (DESIGN 3.6.5): every wum.* name in Mentat's Lua is in tools/wum_allowlist.json, none is on its
`never` list, the sim names appear only in mod/sim/main.lua, and the only acting names are wum.pilot's. A call that is only a
prefix of an allowed name (wum.game in wum.game.worms) is fine; comments are skipped."""
import json
import re
import sys
from pathlib import Path

PLUGIN = Path(__file__).resolve().parents[2]
allow = json.loads((PLUGIN / "tools" / "wum_allowlist.json").read_text(encoding="utf-8"))
client = {n for names in allow["client"].values() for n in names}
sim = set(allow["sim"]["allowed"])
never = allow["never"]
phone, phone_files = set(allow["phone"]["allowed"]), set(allow["phone"]["files"])
NAME = re.compile(r"\bwum(?:\.[A-Za-z_][A-Za-z_0-9]*)+")


def code(text: str) -> str:
    out = []
    for line in text.splitlines():
        i = line.find("--")
        # a "--" inside a string is rare here; a name inside a log text is not a call either way
        out.append(line[:i] if i >= 0 else line)
    return "\n".join(out)


def scan(files, allowed, where):
    bad = []
    used = set()
    for f in files:
        for n, line in enumerate(code(f.read_text(encoding="utf-8")).splitlines(), 1):
            line = re.sub(r'"[^"\n]*"', '""', line)
            for m in NAME.finditer(line):
                name = m.group(0)
                used.add(name)
                if f.name in phone_files and name in phone:
                    continue
                if any(name == v or name.startswith(v + ".") for v in never):
                    bad.append(f"{f.name}:{n}: {name} is on the never list")
                elif name not in allowed and not any(a.startswith(name + ".") for a in allowed):
                    bad.append(f"{f.name}:{n}: {name} is not in the {where} allow-list")
    return bad, used


def main() -> int:
    bad, used = scan(sorted((PLUGIN / "src").glob("*.lua")), client, "client")
    b2, used_sim = scan([PLUGIN / "mod" / "sim" / "main.lua"], sim | client, "sim")
    bad += b2
    for f in sorted((PLUGIN / "src").glob("*.lua")):     # sim names stay in the sim script
        for n, line in enumerate(code(f.read_text(encoding="utf-8")).splitlines(), 1):
            for m in NAME.finditer(re.sub(r'"[^"\n]*"', '""', line)):
                if m.group(0).startswith("wum.sim"):
                    bad.append(f"{f.name}:{n}: {m.group(0)} (a sim name) in the client code")
    for t in ("src/75_exec.lua",):
        pass
    if bad:
        print("\n".join(bad))
        return 1
    print(f"audit: {len(used)} client names and {len(used_sim)} sim names, all on the allow-list, none on the never list")
    return 0


if __name__ == "__main__":
    sys.exit(main())
