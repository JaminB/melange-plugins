# Mentat

Computer teams for Worms Ultimate Mayhem, as allies or opponents, online and offline. A content mod: in an online match
every player needs it. Needs Melange 0.21.0 and Landsraad 1.3.0.

## Levels

| Level | Plays like |
| --- | --- |
| CPU 1 to CPU 5 | The game's own CPU players of those levels. |
| God | Not offered for computer players yet. The best chess move on a phone earns it. |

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

A persona changes which good move is picked, never how well the level aims. So far the differences in play are small:
the tests have not yet shown that one persona plays measurably unlike another. Each has invented team and worm names, a
look, and one of the game's own voices. Each team strays a little from its persona, and each worm from its team, by the
team's seed.

Worms also have moods: a team that was hurt holds a grudge, a weak one grows careful, one that lost a worm grows angry, one
that is ahead shows off. They say so in speech bubbles, which every player sees alike. Some personas say a lot, some little.

## When a player leaves or stops playing

With takeover on in the match rules, Mentat plays the seat so the match goes on.

| What happens | Who plays the seat |
| --- | --- |
| A player's machine drops | The host's Mentat, at CPU 3, from that seat's next turn. A Mentat team whose owner left moves to the host and keeps its level, persona and seed. |
| A player does nothing for 2 own turns (AFK) | Their own machine's Mentat, at CPU 3. The host takes the seat on its own. |
| The host chooses | Mods > Mentat > Seats lists every player's seat with a Take button (host only). |

A seat played this way writes no stats and no save. A worm of the seat says so in a speech bubble, and says so again when the seat
goes back or moves to another machine.

**Take back.** The player whose seat a Mentat plays sees a note and can take it back with F8, the button in Mods > Mentat >
Seats, or Mods > Mentat > Take back my seat. During another player's turn it says "Queued until your next turn", and the seat
returns at the end of the player's own next turn.

## Play from your phone

With Melange's phone companion, up to four people at one PC play a team of their own, each from their phone. Mentat carries
out their orders, at the level their chess move earned. [docs/phone.md](docs/phone.md) has the details.

## Other plugins' weapons

Mentat reads each weapon's live values in the match, so a plugin that changes a weapon changes how Mentat uses it. A new
weapon counts as the one it is a copy of. Its plugin can describe it further with the `ai` block of its `spice.json`.
Mentat also learns from every shot whether a plugin's weapon does more or less than its numbers say.

## Files

| File | Holds |
| --- | --- |
| `mod/spice.json` | The `aiCatalog`: levels, personas, names, voices, looks. |
| `mod/client/levels.lua` | The level tables. |
| `mod/client/personas.lua` | The personas' styles. |
| `mod/client/arsenal.lua` | The game's weapons, generated from Melange's `docs/re/arsenal.json` by `tools/gen_arsenal.py`. |
| `mod/client/taunts.lua` | What the personas' worms say. |
| `mod/client/init.lua` | Generated from `src/` and the four files above by `tools/build_lua.py`. Do not edit it. |
| `mod/sim/main.lua` | The sim side, Lua 5.0: moods, and who says which line. Silent in a match without computer teams. |

```
python tools/build_lua.py
python tools/tests/run_tests.py
```

`tools/tests/dune_names.txt` lists names from the Dune books and screen. A test checks that no team or worm name is one, and that no taunt uses one.

## Licence

MIT. Mentat ships no game assets: voices and looks are named, and the game loads its own.
