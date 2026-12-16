## 1.0.0

- Movement: every level walks, drops, jumps (CPU 2 and up) and backflips (CPU 4 and up) along routes of the game's own navigation graph, corrected on the way, picks up crates, and retreats after a shot; God never takes a fall that hurts.
- Seat takeover: a taken seat is played by Mentat at CPU 3 (a player who left, one who is AFK, or a seat the host takes by hand), with
  Take back, and speech bubbles for it.
- First version. Needs Melange 0.21.0 and Landsraad 1.3.0.
- Walkers and flyers: the Sheep and the Old Woman are set off beside their target, the Super Sheep and the Scouser steered to it.
- The arsenal: every level plays the turn utilities (Flood, Surrender, Change Worm, Bubble Trouble, Redbull) and the Starburst, and sets the fuse of its grenades.
- Phone teams: every aimed weapon and every enemy can be ordered, so a worm can be sent somewhere to shoot from; the pairs with a shot from where it stands are marked. The shot is searched where the worm ends up, and when there is none it skips the turn and says why: nothing is fired that was not ordered. Without an order the bazooka is only fired where it hurts none of its own team.
- Phone teams: the badge over a phone's team reads "Phone".
- Phone teams: online, a phone only plays a team that runs on its own PC.
- Phone teams: the land seen from above is mapped for the phone's map, and followed as it changes (`mod.mentat.terrain`).
- Phone teams: a turn whose clock never starts still waits for the phone, walks and shoots instead of being skipped.
- Phone teams: a move tapped in time still counts when the phone link or a busy game delays it (Mentat waits 4 s past its stop).
- Phone teams: up to 3 stops walked in order, with crates a small detour away picked up, and a move-only order that never fires.
  A phone's walk, and the retreat after its shot, keep off landmines, the water and drops that hurt, and the result says what was reached and picked up.
- Phone teams: the walk to a phone's stops is searched in short slices on a map with landmines too, so it no longer runs out of
  Melange's instruction budget (the worm then fired from where it stood and called its stop unreachable).
