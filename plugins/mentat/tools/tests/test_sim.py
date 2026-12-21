#!/usr/bin/env python3
"""mod/sim/main.lua is Lua 5.0 for the match VM: no BOM, LF, ASCII, and none of the later syntax that is easy to slip in."""
import re
import sys
from pathlib import Path

SIM = Path(__file__).resolve().parents[2] / "mod" / "sim" / "main.lua"


def code_only(text: str) -> str:
    """Blanks the comments and strings."""
    pat = r"--\[\[.*?\]\]|--[^\n]*|\[\[.*?\]\]|\"(?:\\.|[^\"\\\n])*\"|'(?:\\.|[^'\\\n])*'"
    return re.sub(pat, lambda m: " " if m.group().startswith("--") else '""', text, flags=re.S)


def problems(raw: bytes) -> list:
    out = []
    if raw.startswith(b"\xef\xbb\xbf"):
        out.append("BOM")
    if b"\r" in raw:
        out.append("CR")
    if any(b > 126 for b in raw):
        out.append("not ASCII")
    code = code_only(raw.decode("latin-1"))
    for what, pat in (("the # operator", r"#"), ("the % operator", r"%"), ("goto", r"\bgoto\b"),
                      ("string.gmatch", r"\bgmatch\b"), ("select", r"\bselect\s*\("), ("//", r"//"),
                      ("a bit operator", r"[&|]|<<|>>|~(?!=)"), ("a method on a string", r"\"\"\s*\)?\s*:")):
        if re.search(pat, code):
            out.append("Lua 5.0 does not have " + what)
    return out


def main() -> int:
    for bad in (b"\xef\xbb\xbfx=1", b"x=1\r\n", b"x = #t", b"x = 5 % 2", b"x = ('a'):rep(2)", b"goto done"):
        assert problems(bad), bad
    good = b"-- # and % in a comment\nx = 'a%d#'\nif x ~= 1 then x = 2 end\n"
    assert not problems(good), problems(good)
    found = problems(SIM.read_bytes())
    for p in found:
        print("sim/main.lua:", p)
    if not found:
        print("sim: all checks passed")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
