#!/usr/bin/env python3
"""No name of the aiCatalog's pools is a Dune character's or house's: invented names only.

tools/tests/dune_names.txt lists the canonical ones. A pool name matches when a run of its words is an entry, whatever
the case, accents and punctuation, or when one of its words is a letter away from a one-word entry of 6 or more letters
(a name that close reads as a misspelling). The persona labels are faction terms, which are allowed, and not checked.
"""
import json
import re
import sys
import unicodedata
from pathlib import Path

HERE = Path(__file__).resolve().parent
PLUGIN = HERE.parents[1]
MIN_ENTRIES = 150


def words(text: str) -> tuple:
    flat = unicodedata.normalize("NFKD", text)
    flat = "".join(c for c in flat if not unicodedata.combining(c)).lower()
    flat = re.sub("['’]", "", flat)
    return tuple(re.findall(r"[a-z]+", flat))


def load_denied() -> set:
    lines = (HERE / "dune_names.txt").read_text(encoding="utf-8").splitlines()
    entries = [w for w in (words(ln.split("#")[0]) for ln in lines) if w]
    dup = {" ".join(e) for e in entries if entries.count(e) > 1}
    assert not dup, f"listed twice: {dup}"
    return set(entries)


def one_edit(a: str, b: str) -> bool:
    if abs(len(a) - len(b)) > 1:
        return False
    i = 0
    while i < min(len(a), len(b)) and a[i] == b[i]:
        i += 1
    return a[i + (len(a) >= len(b)):] == b[i + (len(b) >= len(a)):]


def match(name: str, denied: set):
    w = words(name)
    for i in range(len(w)):
        for j in range(i + 1, len(w) + 1):
            for run in (w[i:j], ("".join(w[i:j]),)):
                if run in denied:
                    return " ".join(run)
    for x in w:
        for d in denied:
            if len(d) == 1 and len(d[0]) >= 6 and one_edit(x, d[0]):
                return d[0]
    return None


def in_line(text: str, denied: set):
    """A taunt is ordinary English, so only exact names count, written as names: capitalised, not a sentence's first word."""
    caps = re.findall(r"(?<![.!?] )(?<!^)\b[A-Z][A-Za-z']+(?: [A-Z][A-Za-z']+)*", text)
    long = re.findall(r"[A-Za-z']{7,}", text)
    return next((m for m in (match(c, denied) for c in caps + long) if m), None)


def main() -> int:
    denied = load_denied()
    assert len(denied) >= MIN_ENTRIES, f"{len(denied)} entries, {MIN_ENTRIES} are needed"
    # the test itself: these must be caught, these must not
    for bad in ("House Atreides", "ATREIDES", "Muad'Dib", "Leto", "House Harkonen", "Shaddàm", "Old Duncan Idaho",
                "Muad Dib"):
        assert match(bad, denied), f"{bad} is not caught"
    for good in ("House Varkesh", "Oskel", "House"):
        assert not match(good, denied), f"{good} is caught as {match(good, denied)}"
    spice = json.loads((PLUGIN / "mod" / "spice.json").read_text(encoding="utf-8"))
    count, hits = 0, []
    for p in spice["aiCatalog"]["personas"]:
        for pool in p.get("names", {}).values():
            for name in pool:
                count += 1
                m = match(name, denied)
                if m:
                    hits.append(f"{p['id']}: '{name}' is too close to '{m}'")
    assert in_line("Kneel to Duncan now.", denied) and in_line("Harkonnen dogs!", denied)
    assert not in_line("Drop your guard, Sir.", denied)
    for text in re.findall(r"^(?!return|  |--|\}).+?(?=\]\],?$|$)", (PLUGIN / "mod/client/taunts.lua").read_text(), re.M):
        count += 1
        m = in_line(text, denied)
        if m:
            hits.append(f"taunts: '{text}' names '{m}'")
    for h in hits:
        print(h)
    print(f"names: {count} names and taunts against {len(denied)} entries, {len(hits)} matches")
    return 1 if hits or not count else 0


if __name__ == "__main__":
    sys.exit(main())
