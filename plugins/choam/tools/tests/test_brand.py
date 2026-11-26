#!/usr/bin/env python3
"""The brand rule: the vendor's name appears nowhere in the plugin (code, comments, docs, data, tests, file names).
Run with python -I (run_tests.py does)."""
from __future__ import annotations

import sys
from pathlib import Path

PLUGIN = Path(__file__).resolve().parent.parent.parent
# Built from pieces so that this file does not match its own scan.
FORBIDDEN = ["bloom" + "berg"]
SKIP_DIRS = {".git", "node_modules", "__pycache__"}
BINARY = {".png", ".jpg", ".jpeg", ".wav", ".ogg", ".zip", ".ttf", ".otf", ".woff", ".woff2"}

hits = []
scanned = 0
for p in sorted(PLUGIN.rglob("*")):
    if not p.is_file() or any(part in SKIP_DIRS for part in p.parts) or p.suffix.lower() in BINARY:
        continue
    scanned += 1
    text = p.read_bytes().decode("utf-8", errors="ignore").lower()
    hay = text + "\n" + str(p.relative_to(PLUGIN)).lower()
    for word in FORBIDDEN:
        if word in hay:
            hits.append(f"{p.relative_to(PLUGIN)}: contains the forbidden vendor name")
if scanned < 10:
    hits.append(f"only {scanned} files scanned: is the tree where the test expects it?")
if hits:
    print("\n".join(hits), file=sys.stderr)
    sys.exit(1)
print(f"test_brand: ok ({scanned} files scanned)")
