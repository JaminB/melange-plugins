# Physics lab

How the shot solver's numbers (`src/50_phys.lua` to `src/54_solver.lua`) were found and how well they hold. Everything was
measured in offline Test matches on Multi.DesertOasis, with wind, by predicting each real shot at its payload's first frame
and comparing. Units: world units and milliseconds.

## Accuracy

| What | Result |
| --- | --- |
| Bazooka, blast point | median 0.1 (n 9; worst 15, before the worm collider was fitted) |
| Acid Spitter, blast point | median 0.3, worst 1.5 (n 7) |
| Grenade, first bounce | median 0.15 to 0.2 |
| Grenade on slopes, blast point | median 0.3, worst 4 (n 7) |
| Holy Hand Grenade, rest point | median 0.1 (n 3) on slopes; 0.2 with one outlier of 193 (n 3) on flat land |
| Crucible, rest point | median 0.3 with one outlier of 216 (n 4) |
| Damage (Bazooka, Grenade, Holy Hand Grenade, Dynamite) | 109 of 113 within 20 %, median exact |
| Drowning (pushed worms by the coast) | right 49 of 55 (89 %); five of the six misses are drownings it did not expect |

The drowning runs (seeds 61, 91, 101) were made after the model was last changed. A case counts as predicted to drown from a
probability of 0.5; pushes under 0.1 are left out, as they hardly move a worm. Damage leaves out worms that died and shots
that went elsewhere than predicted.

The large outliers are unexplained. All had worms near the aim, so Assisted Shot picking another direction than the model is
the likely cause.

## Constants that were fitted

| Constant | Value | From |
| --- | --- | --- |
| `wormHit`, `wormUp` | 10, 7.2 | bounces off worms: the contact normal points from 7.2 over the worm's position |
| `drown` | 7 | alive at -6.9 under a sea at 0, drowned at -7.2 |
| `slideFrom` | 0.2 | 154 landings: worms faster than this along the land slid, with a few exceptions either way |
| Assisted Shot | Beginner 0.06 / 2, Standard 0.04 / 1, Pro 0.015 / 1 | decompiled (0x583d40); accounts for launches 0.04 to 0.06 rad off the aim |
| Fire Punch reach | 30 | hit at 28, missed at 38 |
| Landmine kinds | plain, cluster (25, radius 58), kicker (12, radius 22.4; push 0.5, radius 200) | 10 mines: 3, 5, 2; the equal shares used are a guess |

## Worth knowing

- The game bends a Mentat team's shots toward enemies, as it does a player's: Assisted Shot. An aiming error added on purpose
  is bent back too.
- A landmine's kind is not known until it goes off. Given the kind, its main blast's damage was exact; the planner gets the mean.
- The Shotgun's second shot must be aimed again: the first throws the target.
- The game tries up to four random variations of a push and takes the first that lands, so drowning is a probability.

## Not measured

The Sentry Gun, the spread of bomblets against the expected damage, the poison cloud's radius, and Assisted Shot at the
Standard and Pro levels (the lab's style is Beginner).
