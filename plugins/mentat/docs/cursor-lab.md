# Cursor lab

How the cursor items' numbers (`src/77_cursor.lua`) were found and how well they hold. The items are the Airstrike, Super
Airstrike, Concrete Donkey, Fatkins, Alien Abduction, Homing Missile, Girder, Sniper Rifle scope and Binoculars, played
through `wum.pilot` (`select`, then `target` or `girder`). Everything was measured offline on Melange 0.20 with the pilot
build `dist-va-pcur`, in Quick Game rules with unlimited ammo, 90 s turns, 1000 health, no crates and no fall damage, two AI
teams of eight worms at CPU 3 and God (levels 3 and 6), one item forced per turn (`MENTAT_TEST.exec{weapons = {...}}`).
Units: world units and milliseconds.

## What the lab found

| Item | Fact | How |
| --- | --- | --- |
| Airstrike | 6 bombs, 47.3 apart along the heading, released at y 681.2 and 0.15 units a ms along it; the landed line is centred 7 units short of the model (`lead`) | the bombs' first sample and `v0`, and the explosions |
| Super Airstrike | 3 bombs, 137 apart, dropped at y 739 with no run; the line is centred 5 units short of the model | the same |
| Fatkins | one bomb released at y 681.2 and 0.15 units a ms; the first blast (radius 115.8) is where the model flies it; three smaller ones (92.6, 69.5, 35) follow along its slide | the explosions |
| Concrete Donkey | falls straight down from 1523 over the point; the blast is the point (median error 0.7) | the explosions |
| Alien Abduction | every worm within 175 of the point in x and z, with open sky over it, loses half its health (1000 -> 500, 966 -> 483, 876 -> 438; no kill); 172 was in, 185 out; a worm under a roof lost nothing | health at the turn end against the worms' distances |
| Homing Missile | launched from the worm's aim, flies a curve to the lock; the missile ended 40 to 50 units from the worm, inside its 98 blast radius in 25 of 31 God uses and 27 of 29 CPU 3 uses; the target worm lost health in 29 of 31 God uses (94 %) and 26 of 29 CPU 3 uses | the flyer's last sample against the locked worm, and the health at the turn end |
| Girder | the box lands within 4.3 units of the asked pose (median 2.8 at CPU 3, 3.1 at God; n 17 and 7); after an `overlap` the kit stays up and the same place 12 or 24 higher is tried; the ghost can be `blocked` by land on the way | the pilot's result |
| Sniper | the scope turns the aim to the point to 0.004 radians; the shot is one fire press | the pilot's result |
| Binoculars | the scope turns and fires once; no damage | the pilot's result |

A strike's heading is sent as `dir` and is the plan's yaw. A bomb that falls on the sea makes no explosion, so a predicted
impact over the sea (y <= 0) is not scored.

## How well the model holds

The planned bombs against the explosions (the largest radius of the use), after the level's aim error is taken out of the
plan. A bomb is scored when the model puts it on land. Final build, the lab runs `lab8` and `lab9`.

| Item | CPU 3 median | God median |
| --- | --- | --- |
| Airstrike | 7.8 | 6.9 |
| Super Airstrike | 1.4 | 1.1 |
| Fatkins (first blast) | 6.4 | 5.1 |
| Concrete Donkey | 0.7 | 1.3 |

The 80th percentile of the Airstrike is 22 and 13: a bomb that lands on a slope or on a worm leaves the model's line.

## Parameters

`CURSOR.P` in `src/77_cursor.lua` holds them; `test_cursor.lua` pins the geometry.
