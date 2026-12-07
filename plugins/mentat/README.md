# Mentat

Computer teams for Worms Ultimate Mayhem, as allies or opponents, online and offline. A content mod: in an online match
every player needs it. Needs Melange 0.21.0 and Landsraad 1.3.0.

**Status: in development.** This folder holds the catalogue, the level tables and the empty client and sim. Nothing here
plays a turn yet.

## Levels

| Level | Plays like |
| --- | --- |
| CPU 1 to CPU 5 | The game's own CPU players of those levels. |
| God | Perfect within what a person could see and press. |

Every level plays through the same inputs a person's machine sends. None reads what a person could not see (what is in a
crate, whether a mine is a dud, an enemy's weapons).

## Personas

| Persona | Style |
| --- | --- |
| Sardaukar | Aggressive, close up, takes risks. |
| Tactician | Calculating and precise. |
| Fremen | Patient, uses the ground. |
| Reaver | Cruel, finishes the weak, careless of splash. |
| Bene Gesserit | Cautious, moves around, likes utilities. |
| Swordmaster | Melee first. |
| Smuggler | Greedy for crates, loves new weapons. |
| Navigator | Long range, rarely moves. |
| Random | The host's machine picks one. |

A persona changes which good move is picked, never how well the level aims. Each has invented team and worm names, a
look, and one of the game's own voices.

## Files

| File | Holds |
| --- | --- |
| `mod/spice.json` | The `aiCatalog`: levels, personas, names, voices, looks. |
| `mod/client/levels.lua` | The level tables. |
| `mod/client/personas.lua` | The personas' styles. |
| `mod/client/init.lua` | Generated from `src/` and the two files above by `tools/build_lua.py`. Do not edit it. |
| `mod/sim/main.lua` | The sim side, Lua 5.0. |

```
python tools/build_lua.py
python tools/tests/run_tests.py
```

`tools/tests/dune_names.txt` lists names from the Dune books and screen. A test checks that no team or worm name is one.

## Licence

MIT. Mentat ships no game assets: voices and looks are named, and the game loads its own.
