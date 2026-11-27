# Sandtide

A content plugin for Worms Ultimate Mayhem that adds the **Sandworms** game style. Most of a Sandworms match is a
normal match played with the [Kindjal](../kindjal) weapons, but the desert keeps time: every map has a sand line, and
every team has an hourglass that runs down on its own turns. When a team's glass empties, its worms still standing below
the line have their tails turned to sand. A cursed worm is stuck, but it can break out: tear its own tail off, lose half
its health and walk again, slowly. Five minutes into the match the water rises.

It needs Melange 0.18.0 or later (worm anchoring, the turn-start hold, ending a turn from the sim, the mode and match
settings, the render-only camera and `wum.draw.mesh`) and Kindjal 1.3.1 or later.

## It is a content mod

Sandtide changes the simulation, so **every player in an online match needs the same version of it** (and of
Kindjal). Melange handles that: a host with Sandtide refuses to start against a player who lacks it or has another
version, and a match recorded with Sandtide replays only with Sandtide. Which worms are cursed, when, and every
break-out are decided by the sim script from simulation state and the players' inputs only, so every machine does the
same at the same tick. The hourglasses, the camera, the break-out show and every effect are local and never feed back
into the game. The rules apply to the Sandworms style only: with Sandtide installed, every other game style plays as
before.

## The rules

Pick **Sandworms** under *Game Style* (or the **Sandworms** mode of Landsraad, which also offers the match settings
below). It is Standard with:

| Setting | Value |
| --- | --- |
| Turn time | 45 s |
| Round time | 5:00, then sudden death |
| Sudden death | the water rises, medium speed |
| Weapons | the Kindjal set; mobility (rope, jetpack, parachute, girders, select worm) is generous so you can climb before the curse |

- **The sand line.** At match start the line is fixed a quarter of the way up from the lowest land you can stand on (the
  water line, when the land reaches under the water) to the highest land (*Sand line height*, 25 % by default). It never
  moves, even when the land under it is blown away. It shows as a glowing band of drifting sand where it meets the land,
  with a faint sand haze over the ground just below it.
- **The team clocks.** Every team has its own hourglass of 3:00 (*Sand clock per team*). It runs only while that team's
  own turn clock runs: the intro ("Ready?"), the time after a shot, the retreat and the settling cost a team nothing,
  and ending a turn early stops the glass. The team's pill at the bottom of the screen shows what is left.
- **The curse.** At the end of the turn in which a team's glass empties, every alive worm of that team that is at rest
  and below the line has its tail turned to sand and is anchored where it stands. Only that team is touched; the others
  are cursed when their own glasses empty. The camera tours each newly cursed worm (about 3.5 s each) before the next
  turn starts, with the game's own HUD out of the picture. If another mod's cut-scene holds the camera at that moment
  (Kindjal's Grave Spade execution), the tour's effects and captions play on and the tour takes the camera as soon as it
  is free. When no worm is below the line, the sands spare the team and play goes straight on. Only a worm at rest
  is cursed: one still jumping, vaulting, flying, sliding or on a rope or jetpack at that moment is spared (it would
  otherwise be pinned in mid-air).
- **Hungry sand** (on by default). After a team's glass is empty, the check runs again at each of its later turn ends,
  so a worm that comes to rest below the line later is cursed too. With it off, each team is struck once. A strike on
  a team that is already spent plays a short jolt and the banner THE SANDS ARE HUNGRY.
- **Flag fall** (off by default). The turn ends the moment the glass empties.
- **A cursed worm** still takes its turns. It can turn on the spot, aim, change weapon and fire. It cannot walk, jump,
  backflip, rope, jetpack, teleport or parachute, and explosions damage it without moving it. Like a worm hit by No More
  Nails, its weapon panel greys out what a nailed worm cannot use: the rope, jetpack, parachute and teleport, and also
  armour, the bridge kit, Red Bull, the melee weapons, the sheep, the Old Woman, Starburst and Scouser. As with No More
  Nails, picking a greyed cell does nothing and the panel stays open, so the next click takes whatever cell is under the
  pointer; pick a usable weapon instead. It has no armour: it takes normal damage, and it drowns when the water reaches
  it: the cast crumbles and floats off as the water reaches it, before the game's own drowning takes it.
- **Teleport.** The Sandworms scheme stocks no teleport: the only one is the Teleport utility that comes out of crates.
  A cursed worm cannot use it (its weapon panel greys it out, and firing it is refused), like the rope, the jetpack and
  the parachute. Girders still work: they move nothing. The other utilities that could move a worm are not stocked
  either (Alien Abduction and Bubble Trouble have no ammo), and an anchored worm's pin holds against anything that
  pushes it.
- **5:00, the water rises.** This is the match's round time, not a team's clock, so curses often come after the water
  has started. The water drop beside the hourglass fills as the round runs down. During every turn intro the HUD steps
  aside, left of "Ready?".

Ammo for the Acid Spitter, Acid Flask and Crucible follows their base weapons (Bazooka, Grenade and Holy Hand Grenade),
as for every Kindjal clone.

## Breaking out

A cursed worm may tear its tail off, once, on its own turn. The trigger is the **Jump key** (the press the anchor
swallows), then the aim, then the Jump key again:

1. **JUMP** opens a break-out window of 4 s. Nothing else changes yet; the hint over the HUD says what to press.
2. **Aim** (raise or lower the aim, as for a shot; any weapon will do) picks the technique, read at the moment of the
   second press: aimed below -25 degrees is **Gnaw**, up to +10 degrees (where every turn starts) is **Rend**, up to
   +40 degrees is **Heave**, and steeper is **Shard**. With *Break-out technique* set to anything but "Player aims to
   choose", the setting picks it instead (Random draws one with the match's own random stream).
3. **JUMP** again, at least half a second after the first, tears the tail off. **BACKFLIP** instead (or waiting out the
   4 s, firing a weapon, or the worm no longer standing still) closes the window and spends nothing; the worm may open
   another one. The game may have no key bound to backflip, in which case waiting out the 4 s is the way to cancel.

The break-out is accepted only while the worm is the active one, cursed, alive, at rest and anchored, with the turn
clock running, and before it has fired this turn (the first shot of a two-shot weapon such as the Shotgun counts). It
ends the turn at once, and the next turn start is held while every client plays the show (about 11 to 12 s):

| Technique | Show | Tail off | Over |
| --- | --- | --- | --- |
| Rend | the two-handed yank | 6.6 s | 11.2 s |
| Gnaw | bite and twist | 7.2 s | 11.8 s |
| Shard | saw with the hourglass glass | 7.6 s | 12.2 s |
| Heave | brace and heave | 6.0 s | 10.8 s |

When the tail comes off, the worm is free for the rest of the match: it is no longer anchored, it cannot be cursed again,
and it **walks at 35 % speed and jumps at 60 % strength** (*Freed worm walk speed* and *jump strength*) and **loses
half of its health** (*Health lost by breaking out*; it keeps 1 hp at least). It drags a furrow of sand behind it as it
goes, and a still pool of sand grows where it stands. A break-out turn is not charged to the team's glass and has no
curse check at its end. A worm that dies or drowns during the show aborts it: the hold is released at once.

With Bloodsand 1.7 and its Blood setting above 0, the tear is gory; without Bloodsand, or with *Blood at the tail
tear* off, it is sand and dust only. CPU worms never break out. With *Breaking out* off, a cursed worm stays cursed as
in Sandtide 1.0, and the hint is not shown.

## The HUD

- One **pill** per team at the bottom of the screen, in the team's colour: a glass and the time left. The team whose
  turn it is, or was last, is larger, and the glass above shows that team's sand. An empty glass shows a cracked glass
  and a red 0:00; a spent team (worms cursed) shows a sand skull.
- The **hourglass** cracks, glows and ticks in the last 15 s of the shown team's glass. When it empties it leaps to the
  centre of the screen and shatters, once per team.
- The **water drop** beside it fills until the water rises, then reads RISING.
- The **break-out hint** appears on a cursed worm's turn: JUMP to tear free, then, once the window is open, a fan of the
  four techniques with the one the aim would pick lit, and "Aim to choose | JUMP to tear | BACKFLIP to stop".

## Sound

Sandtide stays well under the game's own effects. The ticking is soft and only in the last 15 s, with a faint pour of
sand over the last 10 s; the glass cracks and shatters as one-shots; the low drone and the wind play only during the
camera tour and stop when it ends (or at the match end, a menu, a reload, or any error). No sound plays more than a few
times a second.

## Match settings

Set by the host, the same for everyone, frozen at the match start. They are the settings of the Sandworms mode, shown
in Landsraad's lobby; without rules (an offline game, or an online game that does not use them) the sim uses the
defaults, which are the values of `mod/sim/tuning.lua`.

| Setting | Default | Range | What it does |
| --- | --- | --- | --- |
| Sand clock per team | 3:00 | 0:30 to 10:00 | Each team's hourglass, running only on its own turns |
| Hungry sand | on | | Later worms of a spent team that rest below the line are cursed too |
| Flag fall | off | | The turn ends the moment the glass empties |
| Sand line height | 25 % | 10 to 50 % | The line above the lowest land, as a share of the land's height range |
| Breaking out | on | | A cursed worm may tear its tail off |
| Break-out technique | player | | Player aims to choose, Random, Rend, Gnaw, Shard or Heave |
| Freed worm walk speed | 35 % | 10 to 100 % | A freed worm's walk speed |
| Freed worm jump strength | 60 % | 30 to 100 % | A freed worm's jump |
| Health lost by breaking out | 50 % | 0 to 90 % | Of the worm's health when the tail comes off |

The mode also lists *Water rises at* (the round time) and *Turn time*, and pins Sudden Death on. The presets are
**Chess clock** (the defaults), **Quick sands** (1:30 clocks), **No escape** (breaking out off) and **Brutal** (2:00
clocks, flag fall on, 25 % walk speed, 60 % health lost).

## Settings

Your own, local: they change only what you see and hear, never the match.

| Setting | Default | What it does |
| --- | --- | --- |
| Camera tour of the cursed worms | on | Off keeps the game's own camera during the curse and the break-outs (the turn start is still held, so the timing is the same for everyone) |
| Curse effects | dramatic | How much dust, shake and sand the curse throws around: subtle, full or dramatic |
| Hourglass size | 1.0 | Scales the hourglass, 0.5 to 2.0 |
| Sound volume | 60 | 0 to 100. Sandtide's own sounds only (the hourglass, the strike, the tour and the break-outs); 0 turns them off |
| Blood at the tail tear | heavy | off, light, heavy or absurd. Needs Bloodsand 1.7; without it the tear is sand only |

## For mod authors

The sim script (`mod/sim/main.lua`) tells the clients what it decided through engine messages. Their exact formats are
in the comment at the top of that file:

- `Sandtide.Line` `"lineY|minY|maxY|teamClockMs|roundMs|phase"`: the line, the land's height range, the full glass, the
  round length, and the phase (0 no glass empty, 1 some glass empty, 2 some team cursed).
- `Sandtide.Clock` `"v1|active|c0,c1,c2,c3|flags|tick|full"`: the active team and each team's milliseconds left.
- `Sandtide.Curse` `"slots|holdTicks|curseTick|intro,per,outro|status|team|seq"`: the cursed slots in tour order, the
  hold, the tick of the curse, how the hold is split, and `ok`, `spared`, `nohold` or `unavailable`.
- `Sandtide.State` `"freed=slot:walk:jump,...|cursed=slot,...|brk=<line>"`: the whole state for a late client.
- `Sandtide.Break` one line per step of a break-out: `a` window opened, `c` cancelled, `s` started, `t` tail off, `e`
  ended, `x` aborted.

The match settings are declared in the `modes` entry of `mod/spice.json`; `mod/sim/tuning.lua` holds their defaults for
a match without rules and is also what a test harness installs a scaled copy of (`tools/sync_tuning.py`). The sim
script carries a verbatim copy of it, and the content hash covers both: a player who edits them has a different
Sandtide from everyone else, and the host refuses the match.

## Limits

- The hourglass sits above the game's team health bars, so it can cover part of the picture; make it smaller with the
  *Hourglass size* setting.
- When land stands between two stops of the camera tour, the camera cuts through a short sand wipe instead of flying
  through it.
- The camera tour is render-only: the game's own camera does not move, so the land the game fades for its own camera can
  show world effects faintly through it.
- Sandtide 1.1 needs Melange 0.18.0; on an older Melange the Store refuses it. Everyone in a match needs the same
  Sandtide version.
- The break-out is for human players: a CPU team's cursed worms never break out.

## Credits

External assets:

| Used in | Source | Author | Licence |
| --- | --- | --- | --- |
| `mod/textures/sand_albedo.png`, `mod/textures/sand_normal.png` | [Ground 097](https://ambientcg.com/a/Ground097) (colour and OpenGL normal maps, 1K-JPG), reduced to 512 px, local contrast and grain added | ambientCG (Lennart Demes) | [CC0 1.0](https://docs.ambientcg.com/license/) |
| `mod/textures/cracks.png` | [Ground 031](https://ambientcg.com/a/Ground031) (displacement map, 1K-JPG), turned into a crack mask and reduced to 512 px | ambientCG (Lennart Demes) | [CC0 1.0](https://docs.ambientcg.com/license/) |

| `mod/fonts/display.png`, `mod/fonts/display.json` | [Lilita One](https://github.com/google/fonts/tree/main/ofl/lilitaone), baked into an outlined bitmap atlas by `tools/make_font.py` and named "Sandtide Display" (Lilita One reserves its font name) | Juan Montoreano | [SIL OFL 1.1](mod/fonts/OFL.txt) |

The ambientCG maps are CC0 (no attribution required; credited anyway). The HUD's text face is a **derived asset**: the
atlas holds printable ASCII only, and the font's licence ships in `mod/fonts/OFL.txt`. Without the two font files
Sandtide falls back to Melange's built-in face.

Everything else is original work made by the scripts in `tools/`, under this plugin's MIT licence:

- The hourglass HUD (`mod/textures/hud/`): frame, glass, sand levels, stream, cracks, glow, shatter frames, water drop,
  readout plate and the team pills with their glyphs, rendered by `tools/make_hud.py`.
- The mode card (`mod/textures/sandworms-card.png`, 384x192), drawn by `tools/make_card.py`.
- The particle sprites (`dust_puff`, `sand_grain`, `sand_swirl`, `sand_band`, `sand_drag`), drawn by `tools/make_sprites.py` (`sand_drag` is the furrow a freed worm drags).
- Every sound in `mod/sounds/`, synthesised from scratch by `tools/make_sounds.py`. No recorded clips are used.

`tools/make_textures.py` rebuilds the three ambientCG-derived textures from the downloaded source maps, which are not
kept in the repository. Nothing is taken from the game.

## Licence

MIT, see LICENSE, for everything the author wrote. Assets listed under Credits keep their own licences. Sandtide is not
made by, affiliated with, or endorsed by Team17.
