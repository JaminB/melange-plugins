# Movement and navigation (src/61_nav.lua, 63_move.lua, 77_route.lua)

How a Mentat worm gets from where it stands to where its plan wants it: stances (places to act from), routes, and the
executor that follows a route by `wum.pilot` holds. Facts marked VERIFIED are from games run for `mentat-move`; the rest is
stated as a model or an inference.

## Who decides what

| Part | Does |
|---|---|
| `NAV` (61) | Indexes `wum.game.nav()`. `NAV.reach` finds the quickest way to every node in reach with the level's allowances (`jump`, `backflip`), a floor over the water, a time and distance cap, and a ban list. It records the kind of the move into each node (`via`), so a stance carries `path` and `kinds`. |
| `MOVE.walk` (63) | The stances of one decision: here, at each crate, beside each enemy, where a jump or a backflip leads (one of each), then an even sample of the reach (up to 900 nodes, nearest first, within the level's `walkBudget`: with fewer, a worm never found a place farther than about 200 units, where stock walks 350 on a turn it moves). Under Sandtide's line, a node below it is kept only when nothing above it is in reach. |
| `MOVE.retreats` (63) | Where a worm can go after its shot. Used by the planner's retreat. |
| `PLAN` retreat (66) | A worm backs away after firing only to a spot with less exposure than where it shot from (stock does so on about one attack turn in five). |
| `EXEC.go` (77) | Follows a stance's route. |

## The executor

- **Walking**: one `hold` of at most 15 ticks (1.225 units a tick) towards the next node, then a look at where the worm is
  (pure pursuit). The Move inputs go by the camera, which a mod cannot read, so the first steps show which way the inputs
  went (and the eight directions are tried in turn when a way is blocked).
- **Forward jump**: walk to the takeoff node (within 2.5 units), `face` the yaw to the landing node, `hold Jump` 3 ticks.
  The worm leaves 15 ticks later; no direction is held in flight (that bends the arc). Before the press the game's own
  `wum.game.sweep` says where the arc lands; a landing more than 1.35 cells from the node, or a damaging one at a level that
  takes no falls, cancels the jump.
- **Backflip**: `face` away from the landing node, then `JumpBack` twice inside the 300 ms window (`sequence`, steps `{"JumpBack", at = 0, ticks = 3}` and `{"JumpBack", at = 9, ticks = 3}`: the input is the first, positional element of a step).
- **Level error**: `movement.jumpError` is the standard deviation of the jump's yaw, times `SKILL.ANGLE` (a starting value
  for calibration, like the aiming error).
- **Hard rules (H1)**: a level that may not jump forward (CPU 1) or backflip (below CPU 4) never gets a route with such a
  move from `NAV.reach`, and `EXEC.go` refuses one again (`allowance`).
- **Falls**: every walking step looks ahead with `wum.game.landRay`, every few units along it and at the slope beyond it (a steep
  shore that slides into the sea is not stepped on; a look the game does not answer is asked again at the next frames, and
  is never read as safe). A hop up a ledge the worm's width does not fit is not tried. The sea always stops a step. A drop of more than 180
  units (damage from there: `floor((-0.3 - vn) * 100) + 1`, the engine's) stops it too at a level whose
  `movement.fallRisk` is 0 (God). The graph's own drops are all under 180 units. Mentat never plans a fall that hurts: stock's
  hurting falls are 0.02 to 0.16 per 10 turns, inside S4's absolute tolerance.
- **Another way**: a move that fails (arc, landing, no takeoff, stuck, fallen below the route) is banned and the route is
  worked out again from where the worm stands, up to three times.
- **Crates**: a stance for a crate ends at the nearest node (within 20 units) and then walks to the crate itself until it is
  gone.
- **Retreat**: after the shot, `EXEC.go` runs the planner's retreat stance in the retreat phase (12 s at most).

## Test switch

`MENTAT_TEST.exec{route = {seed, dist = 600, min = 80, want = "any" | "jump" | "backflip" | "hop" | "crate", cycle = {...}}}`
([Testing] Enabled=1): every Mentat turn only goes to one of the places its level could reach (from `dist` units, at least
`min` units of route) and ends. Each turn logs `route: {json}` (target miss, moves, what the engine's move state showed:
`seenJumps`, `seenFlips`, `falls`) and, at the next turn, `route-after: {json}` (the worm's health, since a fall's damage is
applied at the turn's end).

## Tastes (calibration values)

`movement.hopJump` and `movement.hopFlip` are points a stance gets when its route has a forward jump or a backflip
(`SCORE.place`). They exist only to fit stock's S3 rates (jumps and backflips per 10 turns); the first values came from the
planner proxy (`tools/tests/plan_world.lua`) and were then corrected by games (the real rates were 1.4 to 1.8 times the
proxy's). They are negative where Mentat jumped more than stock.

## A turn's frame

A callback has an instruction budget (500000 a call) and three faults silence the mod for the session. Every search inside a
turn (`NAV.reach`, `NAV.nearest` for a reroute) gives up the frame at a full slice (`pauser()` in `77_route.lua`); one that did
not made Mentat go silent after the first few moves of a match.
