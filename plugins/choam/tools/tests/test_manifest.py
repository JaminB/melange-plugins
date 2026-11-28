#!/usr/bin/env python3
"""mod/spice.json and store.json: the rules the Store applies that can be checked offline, plus CHOAM's own (client-only,
Melange 0.18, the declared network sources, the open hotkey). Run with python -I (run_tests.py does)."""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

PLUGIN = Path(__file__).resolve().parent.parent.parent
fails = 0


def check(cond, what):
    global fails
    if not cond:
        fails += 1
        print("  FAIL: " + what, file=sys.stderr)


spice = json.loads((PLUGIN / "mod" / "spice.json").read_text(encoding="utf-8"))
store = json.loads((PLUGIN / "store.json").read_text(encoding="utf-8"))

check(spice["id"] == "choam" and spice["name"] == "CHOAM", "id and name")
check(PLUGIN.name == spice["id"], "folder name equals the id")
check(spice["kind"] == "client-only", "client-only")
check(spice["melange"]["range"] == ">=0.18.0", "needs Melange 0.18.0 or later (and no upper bound)")
check(spice["permissions"].get("unsafe") is False and spice["permissions"].get("filesystem") == "none", "permissions")
check("network" not in spice["permissions"], "permissions.network stays absent (the declaration is network.sources)")
check(1 <= len(spice["description"]) <= 400, "description length %d" % len(spice["description"]))
check(spice.get("defaultEnabled", True) is True, "defaultEnabled")
check(spice["entry"] == {"client": "client/init.lua"}, "client entry only")
check((PLUGIN / "mod" / "client" / "init.lua").is_file(), "the generated client entry exists")

sources = spice["network"]["sources"]
check(set(spice["network"]) == {"sources"}, "network has exactly the key sources")
check(1 <= len(sources) <= 32 and len(set(sources)) == len(sources), "1 to 32 unique sources")
check(all(re.fullmatch(r"[a-z0-9][a-z0-9-]{1,31}", s) for s in sources), "source ids match the pattern")
check("rss-googlenews" not in sources, "no Google News source")
check("yahoo-chart" in sources, "yahoo-chart is declared (high risk, off until the player enables it)")
for needed in ("coinbase", "sec-data", "treasury-rates", "frankfurter", "nyfed-rates", "fred-graph", "gdelt-doc"):
    check(needed in sources, needed + " is declared")

settings = {s["key"]: s for s in spice["settings"]}
check(all(s.get("label") for s in spice["settings"]), "every setting has a label")
check(settings["keyOpen"]["default"] == "Ctrl+Shift+T", "keyOpen defaults to Ctrl+Shift+T")
check(settings["keyOpen"]["options"] == ["Ctrl+Shift+T", "Alt+T", "Ctrl+Shift+Y"], "keyOpen options")
check(not any(re.fullmatch(r"F\d+", o) for o in settings["keyOpen"]["options"]),
      "the toggle is not an F-key (F8 is EQUITY inside the terminal)")
check(settings["debug"]["label"] == "Debug hooks" and settings["debug"]["default"] is False, "debug setting")
check(settings["equitySource"]["options"] == ["yahoo", "twelvedata", "none"], "equitySource options")
for k, s in settings.items():
    check(s["type"] in ("int", "bool", "enum"), k + " type")
    if s["type"] == "enum":
        check(s["default"] in s["options"], k + " default is an option")

check(store["storeVersion"] == 1 and store["licence"] == "MIT", "store.json licence")
check("versions" not in store, "store.json has no versions[] (the release workflow adds it)")
check(1 <= len(store["categories"]) <= 3 and set(store["categories"]) <= {
    "graphics", "gameplay", "maps", "weapons", "audio", "interface", "tools", "libraries"}, "categories")
check((PLUGIN / "LICENSE").read_text(encoding="utf-8").startswith("MIT License"), "LICENSE is MIT")

changelog = (PLUGIN / "CHANGELOG.md").read_text(encoding="utf-8")
m = re.search(r"^## " + re.escape(spice["version"]) + r"\s*\n(.*?)(?=^## |\Z)", changelog, re.S | re.M)
check(m is not None, "CHANGELOG has a section for " + spice["version"])
if m:
    check(0 < len(" ".join(m.group(1).split())) <= 2000, "the changelog section is at most 2000 characters")

if fails:
    sys.exit(1)
print("test_manifest: ok")
