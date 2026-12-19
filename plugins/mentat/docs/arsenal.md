# The arsenal: who plays what

Every panel item of the stock table (`mod/client/arsenal.lua`, from Melange's `docs/re/arsenal.json`) has a family model in
`src/64_family.lua`. This page is for the items of `mentat-arsenal`: fuse and bounce choice, things put down, guns, melee, and
the turn utilities. Cursor items, walkers, rope and flight belong to their own tasks.

## Items the solver plays (src/54_solver.lua, via the solver-backed model of src/64_family.lua)

| Family | Items | What the executor does (src/75_exec.lua `EXEC.shoot`) |
|---|---|---|
| fuse/bounce | Grenade, Cluster Grenade, Holy Hand Grenade, Banana Bomb | picks the fuse the solver chose (`wum.pilot.fuse`, 1 to 5 s), always the low bounce (`wum.pilot.bounce("lo")`: the game has no other), aims, holds the charge, fires; a weapon with `HasAdjustableHerd` gets the most it has ammo for (`wum.pilot.herd`; no stock item has one) |
| parabolic | Bazooka, Gas Canister, Poison Arrow, the Weapon Factory weapon (as its base) | aim, charge, fire |
| hitscan | Shotgun (two shots, each aimed anew), Sniper Rifle | aim, fire; the second shot after the first's victims have come to rest, and 4 s after a shot that hit (an earlier press is lost); with no second shot to make, Skip Go ends the turn |
| melee | Baseball Bat, Fire Punch, Prod, No More Nails | walk to reach, face (or aim), one press |
| placed | Dynamite, Landmine, Sentry Gun | one press; then the retreat the planner chose, as far as the item's delay allows |

## Turn utilities (src/76_utility.lua)

Where the game gives no number for the worth of an item, the value is a rule of thumb. A level's weights still move it, and no
level ever takes an item to zero. The rules below are INFERENCES, not measurements.

| Item | Worth | Use | Ends the turn |
|---|---|---|---|
| Skip Go | nothing: the planner's fallback | one press (`wum.pilot.skip`) | yes |
| Flood | the enemies the sea will cover (feet 8 units under a rise of 43, VERIFIED in re-arsenal), 60 % of a drowning each, against the same for the side's own worms | one press, then the rise is watched | yes |
| Surrender | only when the side cannot win: every worm of it at 15 health or less and under 12 % of the enemy's health | one press; the game takes the team out 3.5 s later (its worms stay in the lists as alive; it gets no more turns) | yes |
| Change Worm | a worm of the team that stands 150 units or more nearer an enemy (a point a 50 units, 8 at most), or a stronger one when this one is under 30 | press, wait for the selection mode, `selectWorm`; the new worm plays on | no |
| Bubble Trouble | what the enemy can see of the worm at its spot (`SCORE.exposure`), 3 more under 40 health | one press; the machine needs flat, free ground in front (0x5504b0), so it turns through eight facings until one is taken, then waits 1.5 s for the bubble | no |
| Redbull | half a crate worth taking that lies 30 or more units above and within 150, or the way out from under Sandtide's line | drink, jump 2.7 s later, flap about every 0.45 s up to 6 times, until the height is reached | no |
| Starburst | the blast at the target against the death of the worm that rides it (a kill of its own: so two or more enemies, or a hopeless side) | face the target, fire, let the rocket climb, steer it with the Fly* keys, set it off in reach of the target or when it passes | yes |

Crate-only items (Double Damage, Crate Shower, Crate Spy, Armour, Low Gravity and the mystery effects) have no input: they
act when the crate is picked up, and the crate stance of the planner is their use.

## What a test may force

`MENTAT_TEST.exec{weapon = "kWeaponGrenade"}` forces one item for every Mentat team; `weaponBy = {["0"] = "kUtilitySurrender"}`
forces it by team slot. A forced utility is used wherever it can be, whatever it is worth; every use writes a line
`used: ... [ok]` (items run by `EXEC.shoot`: the panel's count went down or an object appeared) or `arsenal: ... [ok]` (the
utilities: the effect its own check saw).

A forced item the solver plays is used even where it does nothing (a Prod hurts nobody), so a test can see it; a match is not touched by that.
