# Rope movement (src/78_rope.lua)

The Ninja Rope is a movement stance for the planner. A worm fires the hook along a line, hangs, pumps the swing, lets go at the
tick that sends it to the place, and lands.

- Model: ROPE.hook / step / letgo / fly / search (fitted to real swings, replayed to 0.05 u in tools/tests/test_rope.lua).
- Stances: ROPE.stances scans 24 bearings x 7 pitches for hooks that land; each candidate is checked by the game's own sweep
  (landing speed, water, swing clear of land).
- Playing: ROPE.go fires the stance's hook, then ROPE.swing plans in a closed loop from the state the game shows. A plan whose
  landing (by the sweep) is more than K.maxPlanMiss (12 u) from the place is not played; the aim is shifted by the sweep miss
  for up to 3 rounds first.
- Landing speed limits: 0.4 u/ms (fallRisk 0) or 0.5 u/ms.
- Test turn: MENTAT_TEST.exec{rope = {seed, min, max, count}}.
