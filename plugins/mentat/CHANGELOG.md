## 1.0.0

- Movement: every level walks, drops, jumps (CPU 2 and up) and backflips (CPU 4 and up) along routes of the game's own navigation graph, corrected on the way, picks up crates, and retreats after a shot; God never takes a fall that hurts.
- Seat takeover: a taken seat is played by Mentat at CPU 3 (a player who left, one who is AFK, or a seat the host takes by hand), with
  Take back, and speech bubbles for it.
- Sandtide: a cursed worm at CPU 3 and up tears its tail off (Jump, aim, Jump) unless it has a kill-grade shot; CPU 5 and God weigh the line like a kill.
- Kindjal: the Grave Spade execution is taken at the level's mechanics share squared (CPU 5 and God every time); a clone's missing fields come from its base.
- Personas change a plan's value by up to half (a quarter before), so the eight play visibly differently.
- First version. Needs Melange 0.21.0 and Landsraad 1.3.0.
- Walkers and flyers: the Sheep and the Old Woman are set off beside their target, the Super Sheep and the Scouser steered to it.
- The arsenal: every level plays the turn utilities (Flood, Surrender, Change Worm, Bubble Trouble, Redbull) and the Starburst, and sets the fuse of its grenades.
- Phone teams: every aimed weapon and every enemy can be ordered, so a worm can be sent somewhere to shoot from; the pairs with a shot from where it stands are marked. The shot is searched where the worm ends up. Without an order the bazooka is only fired where it hurts none of its own team.
- Phone teams: an attack order ends in an attack. With no clear shot from where the worm stands it walks to a place that has one (for a
  Fire Punch or a bat right up beside the enemy), no further than its level allows; if the chosen weapon cannot do it, another is
  used on the same enemy, and only then is the nearest enemy that can be hit shot at instead. It skips only when nothing can be hit,
  and never takes a shot known to hurt its own team. The phone is told what was changed and why, and which weapons need a walk.
- Phone teams: a shot counts only when it hits the enemy it is for, not just somebody beside it.
- Phone teams: places to shoot from are looked for all over the worm's reach, not only close by, and a weapon is only said to reach
  nobody when every place was tried. Poison counts as hitting an enemy, and as harm to the own team; the Sentry Gun can be ordered;
  the Starburst, which kills the worm that rides it, no longer. A press the game does not take no longer ends the order.
- Guns with two or three shots: when the target is dead or out of reach after the first, the turn ends at once instead of waiting
  for the clock (two minutes for a phone). The second shot after a hit waits until the game takes it; before, it could be lost.
- Phone teams: a worm that gets stuck, lands wide of its mark or slides off its route finds another way from there, round what
  stopped it. It looks at the whole step and at where walking off a ledge would take it, so it no longer walks into a fall that hurts.
- Phone teams: the badge over a phone's team reads "Phone".
- Phone teams: up to four people at one PC, each with a phone of their own. `mod.mentat.state` lists the phone teams (`phones`), whose
  turn it is (`turnTeam`) and each one's last result (`results`); results and events say their `team`, and an order for the `next`
  turn may name its `team` and is never used by another.
- Phone teams: below zero. An answer of level 0 (a chess move that threw the game away) has the worm walk nowhere and fire at
  its own feet: straight down, at the least power and the shortest fuse, with the ordered weapon if it can hurt it, else the panel's
  explosive that would hurt it most (dynamite is put down at its feet, and it does not run from it). With nothing that can, it
  ends its turn. The result's reason is `self_destruct` or `self_destruct_failed`.
- Phone teams: the options say each level's walk limit (`reach`) and, for a weapon whose shell goes off once, the radius of its
  blast (`blast`), for the rings on the phone's map. Never for a gun, a blow, bomblets or a strike.
- Phone teams: a stop the worm cannot walk to is flown to, with a jetpack in the panel: from where it stands, or from as near as it
  can walk. One flight a stop, up to 800 units, only to level ground clear of the sea, landmines and other worms, and by a path clear
  of walls; with no such landing it stays on foot.
- Phone teams: "then hide here". An attack order may name `hide`, a point the worm runs to after its shot instead of a retreat of
  its own, by a phone walk's rules (no water, no drop that hurts, no mine) and as far as those and the retreat's clock allow. The
  options say `hide` = true; the result says `hid`, whether it got there. A move only keeps no such point, and below zero never hides.
- Phone teams: online, a phone only plays a team that runs on its own PC.
- Phone teams: the land seen from above is mapped for the phone's map, and followed as it changes (`mod.mentat.terrain`).
- Phone teams: a turn whose clock never starts still waits for the phone, walks and shoots instead of being skipped.
- Phone teams: a move tapped in time still counts when the phone link or a busy game delays it (Mentat waits 4 s past its stop).
- Phone teams: up to 3 stops walked in order, with crates a small detour away picked up, and a move-only order that never fires.
  A phone's walk, and the retreat after its shot, keep off landmines, the water and drops that hurt, and the result says what was reached and picked up.
- Phone teams: the walk to a phone's stops is searched in short slices on a map with landmines too, so it no longer runs out of
  Melange's instruction budget (the worm then fired from where it stood and called its stop unreachable).
- Phone teams: the PC that plays a phone team shows its stage on screen ("choosing a plan", "solving the puzzle, 0:34", then "Level 5!" or "Below zero!"), never the weapon, target or points.
