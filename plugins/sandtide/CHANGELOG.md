## 1.2.0

Eight teams, and hints for computer players. Needs Melange 0.18.0 or later; 5 to 8 teams need Melange 0.21.

- Sandtide plays with up to 8 teams: every team has its own glass and its own pill, and the pills shrink to fit a row of
  up to 8. With 4 teams or fewer nothing changes: the match and the clock message are exactly Sandtide 1.1's, so old
  recordings still replay.
- A team's pill, hourglass and the name of a cursed worm use the colour of the team's alliance, so a human and its ally
  share one.
- New for computer players (Melange 0.21): the `ai` hints in the manifest (the sand line, the team clock, the curse and
  the break-out with its aim bands) and the notes `sandtide.line`, `sandtide.clock` and `sandtide.curse`. Presentation
  only: the match plays the same with or without them.

## 1.1.1

- Worms 17-32 get the sand curse and freed state when the core plays 32 worms (Melange 0.20). Their sand coat is not drawn
  (the petrify shader covers 16 worms); on a 16-worm core nothing changes.

## 1.1.0

Sandtide's chess clock, and breaking out. Needs Melange 0.18.0 or later and Kindjal 1.3.1 or later.

- Every team has its own 3:00 hourglass, which runs only on its own turns. When it empties, that team's worms below the
  sand line are cursed at the end of that turn. The water still rises at 5:00 for everyone.
- A cursed worm can tear its tail off: JUMP, aim to choose Rend, Heave, Shard or Gnaw, JUMP again. It is then free, walks
  at 35 % speed, jumps at 60 % and loses half its health. The show ends the turn and is the same on every machine.
- Hungry sand: a spent team's worms that later rest below the line are cursed too.
- A new HUD: a pill per team with its time, one shatter per team, a water drop for the round clock and break-out hints.
- Sandworms is now a Melange mode with match settings (clock, hungry, flag fall, line height, breaking out, technique,
  walk, jump and health cost) and the presets Chess clock, Quick sands, No escape and Brutal.
- New player setting: Blood at the tail tear (needs Bloodsand 1.7). A freed worm drags a furrow of sand and leaves a
  pool; new sounds for the tear, the gnaw, the glass saw and the sand.
- The first turn is no longer mistaken for an intro by the hourglass.
- Polish: the HUD's text is in a chunky display face, with larger pills and hints; the torn tail looks like a worm's
  tail under a sandstone crust; sand sprays as fine grains; the wipes are drifting dust; the curse tour hides the game's
  HUD and waits for a camera another mod holds.

## 1.0.2

- A cursed worm stays cursed even when another mod frees it. Kindjal 1.4's Grave Spade execution pins both worms and
  frees them at its end; on the turn end where the curse struck, that freed a cursed worm too. Every alive cursed worm
  is now anchored again at each turn start.

## 1.0.1

Fixes the false "desync at tick 9004" that Wormsign reported against one player at 3:00 in every online Sandworms match.
No rule or timing of the mode changes; the game itself never desynced from it.

- Wormsign hashes this mod's globals and storage on every tick the sim script runs, and Melange 0.11.0 and 0.11.1
  demote that hash to every 10 ticks on a machine where it measures slow. The demoted machine then folds a stale hash
  into the tick where the hourglass empties (phase 0 to 1) while everyone else hashes the fresh one, so the faster
  machines reported a desync of `mod.sandtide.env` at tick 9004 (3:00.08) with every engine value equal.
- The sim script now keeps the hashed state small (tuning values are locals, the storage table is no longer also a
  global, which was walked twice), polls the round clock every 50 ticks instead of 5 and stops polling once the
  hourglass is empty, so the digest runs on about 2 % of ticks. That makes the false desync far less likely on
  Melange 0.11.0 and 0.11.1; Melange 0.11.2 removes the cause (no demotion). The hourglass is still armed within 1 s
  of 3:00; the curse still strikes at the next turn end.
- When the round clock cannot be read, the hourglass now waits and the read is retried at every poll. It no longer
  falls back to counting sim ticks or assumes a five-minute round, which could arm the strike on a different tick on
  one machine.

## 1.0.0

Sandtide's first release. Needs Melange 0.11.0 or later and Kindjal 1.3.1 or later.

- The Sandworms game style: Standard with 45 s turns and a five-minute round, then the water rises (medium speed),
  played with the Kindjal weapons. Other game styles are not affected.
- A sand line on every map, shown as a glowing band of drifting sand.
- An hourglass at the bottom of the screen counts down to 3:00 (cracks, glow and ticks in the last 15 s). At 3:00 it
  shatters, then fills a water drop until the water rises.
- At the next turn end every worm resting below the line has its tail turned to sand. It keeps its turns and can aim
  and fire, but it can never move again, and explosions no longer push it. It still takes damage and drowns when the
  water reaches it.
- The camera tours every cursed worm on every team before the next turn starts.
- Cursed worms keep their sand coat and mound for the rest of the match. The cast crumbles away when the water reaches
  them.
- Quiet sound, with a *Sound volume* setting.
- Content mod: every player in an online match needs the same version.
