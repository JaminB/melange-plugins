## 1.0.0

- Movement: every level walks, drops, jumps (CPU 2 and up) and backflips (CPU 4 and up) along routes of the game's own navigation graph, corrected on the way, picks up crates, and retreats after a shot; God never takes a fall that hurts.
- Seat takeover: a taken seat is played by Mentat at CPU 3 (a player who left, one who is AFK, or a seat the host takes by hand), with
  Take back, and speech bubbles for it.
- First version. Needs Melange 0.21.0 and Landsraad 1.3.0.
- Walkers and flyers: the Sheep and the Old Woman are set off beside their target, the Super Sheep and the Scouser steered to it.
- The arsenal: every level plays the turn utilities (Flood, Surrender, Change Worm, Bubble Trouble, Redbull) and the Starburst, and sets the fuse of its grenades.
- Phone teams: the shots offered are only ones that can be taken from where the worm stands, and an order is shot as offered at every level of answer. An order with stops keeps its weapon and target, and a shot that could not be taken says so (fallback_shot).
- Phone teams: online, a phone only plays a team that runs on its own PC.
- Phone teams: the land seen from above is mapped for the phone's map, and followed as it changes (`mod.mentat.terrain`).
- Phone teams: a move tapped in time still counts when the phone link or a busy game delays it (Mentat waits 4 s past its stop).
- Phone teams: up to 3 stops walked in order, with crates a small detour away picked up, and a move-only order that never fires.
  A phone's walk keeps off landmines, the water and drops that hurt, and the result says what was reached and picked up.
