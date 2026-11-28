#!/usr/bin/env python3
"""Keep Landsraad's vendored copy of Holo's UI kit honest.

The kit is Holo's skin, widgets, atlas, fonts and the generators that draw the art. Landsraad copies it byte for byte
(so it looks the same and a Holo fix can be pulled on purpose). tools/kit.lock.json records the Holo commit the copy
came from and the sha256 of every vendored file at that commit.

  python tools/sync_kit.py --check            every vendored file still has the recorded hash; where the Holo commit
                                              exists in this repo, the recorded hashes match Holo's files there
  python tools/sync_kit.py --diff [--ref REF] show which files differ from Holo at REF (default origin/main)
  python tools/sync_kit.py --update [--ref REF]  copy the kit from Holo at REF and rewrite the lock

A file Landsraad has changed on purpose (new card frames in make_panels.py, say) goes in the lock's "diverged" map with
a one-line reason: --check then requires the recorded hash of the Landsraad copy instead, and --diff reports it as
diverged. Nothing else may differ.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import subprocess
import sys
from pathlib import Path

PLUGIN = Path(__file__).resolve().parent.parent
REPO = PLUGIN.parent.parent
LOCK = PLUGIN / "tools" / "kit.lock.json"
HOLO = "plugins/holo"

# Paths relative to a plugin folder, the same in Holo and Landsraad.
KIT = [
    "src/55_atlas.lua",
    "src/60_skin.lua",
    "src/70_widgets.lua",
    "mod/fonts/OFL.txt",
    "mod/fonts/body.json",
    "mod/fonts/body.png",
    "mod/fonts/body_s.json",
    "mod/fonts/body_s.png",
    "mod/fonts/display_s.json",
    "mod/fonts/display_s.png",
    "mod/fonts/tag.json",
    "mod/fonts/tag.png",
    "mod/textures/ui/cursor.png",
    "mod/textures/ui/icons.png",
    "mod/textures/ui/panels.png",
    "tools/_art.py",
    "tools/fonts.lock.json",
    "tools/make_font.py",
    "tools/make_icons.py",
    "tools/make_panels.py",
]


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def git(*args: str) -> bytes | None:
    r = subprocess.run(["git", "-C", str(REPO), *args], capture_output=True)
    return r.stdout if r.returncode == 0 else None


def holo_at(ref: str, rel: str) -> bytes | None:
    return git("show", f"{ref}:{HOLO}/{rel}")


def load_lock() -> dict:
    return json.loads(LOCK.read_text(encoding="utf-8"))


def write_lock(lock: dict) -> None:
    LOCK.write_text(json.dumps(lock, indent=2) + "\n", encoding="utf-8")


def check() -> int:
    lock = load_lock()
    commit, files, diverged = lock["holoCommit"], lock["files"], lock.get("diverged", {})
    errors = []
    if sorted(files) != sorted(KIT):
        errors.append("kit.lock.json lists different files than sync_kit.py's KIT")
    for rel in KIT:
        p = PLUGIN / rel
        if not p.is_file():
            errors.append(f"{rel}: missing")
            continue
        have = sha(p.read_bytes())
        if rel in diverged:
            if have != diverged[rel]["sha256"]:
                errors.append(f"{rel}: differs from the recorded diverged copy ({diverged[rel]['reason']})")
        elif have != files.get(rel):
            errors.append(f"{rel}: changed locally but not listed in 'diverged' (sync_kit.py --diff)")
    have_commit = git("cat-file", "-t", commit) is not None
    if have_commit:
        for rel in KIT:
            theirs = holo_at(commit, rel)
            if theirs is None:
                errors.append(f"{rel}: not in Holo at {commit[:8]}")
            elif sha(theirs) != files.get(rel):
                errors.append(f"{rel}: the lock's hash is not Holo's at {commit[:8]}")
    for e in errors:
        print("sync_kit: " + e, file=sys.stderr)
    if errors:
        return 1
    print(f"sync_kit: ok ({len(KIT)} files, Holo {commit[:8]}{'' if have_commit else ', commit not in this clone: hashes only'})")
    return 0


def diff(ref: str) -> int:
    lock = load_lock()
    diverged = lock.get("diverged", {})
    bad = 0
    for rel in KIT:
        theirs = holo_at(ref, rel)
        mine = (PLUGIN / rel).read_bytes() if (PLUGIN / rel).is_file() else None
        if theirs is None:
            print(f"gone     {rel}")
            bad += 1
        elif mine is None:
            print(f"missing  {rel}")
            bad += 1
        elif sha(theirs) != sha(mine):
            print(("diverged " if rel in diverged else "differs  ") + rel)
            bad += 1
    print(f"sync_kit: {bad} of {len(KIT)} files differ from Holo at {ref}")
    return 0


def update(ref: str) -> int:
    rev = git("rev-parse", "--verify", ref + "^{commit}")
    if rev is None:
        print(f"sync_kit: cannot resolve {ref}", file=sys.stderr)
        return 1
    commit = rev.decode().strip()
    lock = load_lock() if LOCK.is_file() else {}
    diverged = lock.get("diverged", {})
    files = {}
    for rel in KIT:
        data = holo_at(commit, rel)
        if data is None:
            print(f"sync_kit: {rel} is not in Holo at {commit[:8]}", file=sys.stderr)
            return 1
        files[rel] = sha(data)
        if rel in diverged:
            print(f"sync_kit: keeping the diverged {rel} (merge it by hand)")
            continue
        dest = PLUGIN / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(data)
    write_lock({"holoCommit": commit, "files": files, "diverged": diverged})
    print(f"sync_kit: copied the kit from Holo at {commit[:8]}; run tools/build_lua.py and the tests")
    return 0


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    g = ap.add_mutually_exclusive_group(required=True)
    g.add_argument("--check", action="store_true")
    g.add_argument("--diff", action="store_true")
    g.add_argument("--update", action="store_true")
    ap.add_argument("--ref", default="origin/main")
    args = ap.parse_args(argv)
    if args.check:
        return check()
    if args.diff:
        return diff(args.ref)
    return update(args.ref)


if __name__ == "__main__":
    sys.exit(main())
