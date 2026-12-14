-- Mentat's level tables: one table per level of the aiCatalog, 1..5 = CPU 1..CPU 5 and 6 = God. Plain data:
-- tools/build_lua.py copies this file into client/init.lua (the game has no require), so run it after an edit.
-- src/20_levels.lua holds the format (every key, its type and range) and refuses a table that breaks it.
--
-- The values here are SEEDS copied from the stock AI's AIParams.CPU<n> tweaks; they are not yet fitted to what the stock
-- AI does in matches (fitted = false). A level's numbers mirror stock CPU<n> once calibration has fitted them. God's
-- values that stock has no source for, and every value marked "design" below, are starting points.
--
--   choice      temperature: the softmax temperature over plan scores (WeightingPlanScoreRandomise; 0 = the best plan).
--               styleMargin: the score share within which the flashier plan wins (God only, design).
--   weights     what a plan is worth: attack (WeightingAttack), damage (WeightingWormHealth), kill
--               (WeightingKillTarget), wormValue (WeightingThisWormValue), wormVital, wormExchange, lastInTeam,
--               poisoned, nearbyWorms, distance (WeightingWormMilesAway), nearbyTargets, humans (PreferAttackHumans; a
--               roster AI team is not a human), explosiveSecondary, explosiveThreat, strikeSecondary,
--               punchThroughLand, multipleUse, variety, crate* (AddScoreCollectSomething, WeightCollect*), move*
--               (AddScoreMove*), teleport, retreat*. ally: the cost of damage to an ally, never below 1.5 (design).
--   error       the stock ShotError* value per family, before calibration turns it into a spread: projectile, direct,
--               directFirst (ShotErrorDirectNonStrafe), strafeScale, strike (world units), memoryGain and memoryRadius
--               (MemoryImproveAccuracy*), mortarMaxAngle (rad). walker, rope, flight: design, copied from projectile.
--   movement    jump, backflip: hard rules. ropeTaste: score points for a place reached by the rope (negative: the level ropes only for a clearly better place). hopJump, hopFlip: score points for a place reached by a jump / a backflip (calibrated to stock's S3 rates). jumpError, walkBudget (the farthest a route goes, in units: stock's
--               ReduceMoveScoreFurtherThan only lowers the score of a place beyond it, and stock walks about 350 units on a turn it moves), smallMove
--               (RandomSmallMoveRange), lateMoveSec (ReduceMoveScoreIfTimeLeftLessThan), reserveSec
--               (ForbidMoveIfWouldLeaveTimeLessThan), healthCrateBelow, flightLookAhead. fallRisk 0..1: design.
--   pacing      sim seconds. thinkMedianSec and thinkSpread: the lognormal wait before the first input (stock's first
--               plan has a median of about 3.3 s). gapSec (DelayBeforeNonFirstMove, at least 0.3 for a CPU level),
--               beforeFireSec (DelayBeforeFire), turnShare: the most of the turn time a wait may take (design).
--   awareness   plugin content only (design): hints, derived (reads a clone's own fields), unknown ("never",
--               "near-best", "try-once": what to do with a scripted clone nobody described), mechanics 0..1.
--   search      workUnits: the plan budget per decision, in candidates and land queries, never in time (design). stances: the
--               places besides its own a worm thinks of acting from (design). threatCheck;
--               strikeDirection (ConsidersStrikeThrustDirection).
--   prior       family and item multipliers (Pref*); an item or family that is not listed is 1.
return {
  { -- level 1
    id = "cpu1", seed = "AIParams.CPU1", fitted = false,
    choice = {
      temperature = 0.5, styleMargin = 0,
    },
    weights = {
      attack = 2, damage = 0.04, kill = 200, wormValue = 1, wormVital = 1, wormExchange = 0.05, lastInTeam = 2,
      poisoned = 0.08, nearbyWorms = 0.02, distance = 0.1, ally = 3, nearbyTargets = 1.5, humans = 0.8,
      explosiveSecondary = 0, explosiveThreat = 0, strikeSecondary = 0, punchThroughLand = 10, multipleUse = 1.5,
      variety = 0.4, crate = 110, crateWeapon = 1, crateHealth = 1, crateHealthPoisoned = 3, crateUtility = 1,
      move = 7, moveIfNotMoved = 20, teleport = 1, retreatDefensive = 1, retreatOffensive = 0,
    },
    error = {
      projectile = 0.34, fuseScale = 1.3, direct = 0.3, directFirst = 0.05, strafeScale = 0.99, strike = 20, memoryGain = 0.2,
      memoryRadius = 200, walker = 0.3, rope = 0.3, flight = 0.3, mortarMaxAngle = 0.5,
    },
    movement = {
      jump = false, backflip = false, jumpError = 0, hopJump = 0, hopFlip = 0, ropeTaste = -6, walkBudget = 900, smallMove = 100, lateMoveSec = 40,
      reserveSec = 10, healthCrateBelow = 25, fallRisk = 1, flightLookAhead = 1,
    },
    pacing = {
      thinkMedianSec = 2.75, thinkSpread = 0.49, gapSec = 2, beforeFireSec = 0.5, turnShare = 0.4,
    },
    awareness = {
      hints = true, derived = false, unknown = "never", mechanics = 0.25,
    },
    search = {
      workUnits = 3000, stances = 4, threatCheck = false, strikeDirection = false,
    },
    prior = {family = {["cursor/strike"] = 1.11, ["fuse/bounce"] = 1.73, hitscan = 2.48, parabolic = 1.38, placed = 0.94, ["walker/flyer"] = 0.38, homing = 2.28, melee = 2.1}, item = {ClusterGrenade = 1.5, HomingMissile = 0.9, GasCanister = 1, Prod = 0.3}},
  },
  { -- level 2
    id = "cpu2", seed = "AIParams.CPU2", fitted = false,
    choice = {
      temperature = 0.45, styleMargin = 0,
    },
    weights = {
      attack = 2, damage = 0.04, kill = 200, wormValue = 1, wormVital = 1.5, wormExchange = 0.1, lastInTeam = 2,
      poisoned = 0.08, nearbyWorms = 0.02, distance = 0.1, ally = 3, nearbyTargets = 1, humans = 1,
      explosiveSecondary = 0.5, explosiveThreat = 1, strikeSecondary = 0.3, punchThroughLand = 10,
      multipleUse = 1.5, variety = 0.4, crate = 280, crateWeapon = 1, crateHealth = 1, crateHealthPoisoned = 3,
      crateUtility = 1, move = 4, moveIfNotMoved = 20, teleport = 1, retreatDefensive = 1, retreatOffensive = 0,
    },
    error = {
      projectile = 0.34, fuseScale = 0.48, direct = 0.2, directFirst = 0.02, strafeScale = 0.98, strike = 10, memoryGain = 1,
      memoryRadius = 200, walker = 0.2, rope = 0.2, flight = 0.2, mortarMaxAngle = 0.5,
    },
    movement = {
      jump = true, backflip = false, jumpError = 0.2, hopJump = 0, hopFlip = 0, ropeTaste = -6, walkBudget = 900, smallMove = 100, lateMoveSec = 30,
      reserveSec = 10, healthCrateBelow = 25, fallRisk = 1, flightLookAhead = 2,
    },
    pacing = {
      thinkMedianSec = 2.05, thinkSpread = 0.43, gapSec = 0.3, beforeFireSec = 0.5, turnShare = 0.4,
    },
    awareness = {
      hints = true, derived = false, unknown = "never", mechanics = 0.4375,
    },
    search = {
      workUnits = 3000, stances = 5, threatCheck = false, strikeDirection = false,
    },
    prior = {family = {parabolic = 1.7, ["fuse/bounce"] = 1.6, hitscan = 0.25, ["cursor/strike"] = 2.96, ["walker/flyer"] = 1.48, homing = 2.36, melee = 0.38}, item = {ClusterGrenade = 1.4, HomingMissile = 0.9, GasCanister = 1, Prod = 0.3}},
  },
  { -- level 3
    id = "cpu3", seed = "AIParams.CPU3", fitted = false,
    choice = {
      temperature = 0.41, styleMargin = 0,
    },
    weights = {
      attack = 2, damage = 0.04, kill = 200, wormValue = 1, wormVital = 3, wormExchange = 0.1, lastInTeam = 2,
      poisoned = 0.08, nearbyWorms = 0.02, distance = 0.1, ally = 3, nearbyTargets = 0.5, humans = 1,
      explosiveSecondary = 0.5, explosiveThreat = 1, strikeSecondary = 5, punchThroughLand = 10,
      multipleUse = 1.5, variety = 0.4, crate = 70, crateWeapon = 1, crateHealth = 1, crateHealthPoisoned = 3,
      crateUtility = 1, move = 5, moveIfNotMoved = 28, teleport = 1, retreatDefensive = 1, retreatOffensive = 0,
    },
    error = {
      projectile = 0.21, fuseScale = 0.4, direct = 0.1, directFirst = 0.01, strafeScale = 0.96, strike = 5, memoryGain = 1,
      memoryRadius = 200, walker = 0.1, rope = 0.1, flight = 0.1, mortarMaxAngle = 1,
    },
    movement = {
      jump = true, backflip = false, jumpError = 0.1, hopJump = 0, hopFlip = 0, ropeTaste = -6, walkBudget = 900, smallMove = 100, lateMoveSec = 30,
      reserveSec = 10, healthCrateBelow = 25, fallRisk = 1, flightLookAhead = 3,
    },
    pacing = {
      thinkMedianSec = 2, thinkSpread = 0.42, gapSec = 0.3, beforeFireSec = 0.5, turnShare = 0.4,
    },
    awareness = {
      hints = true, derived = true, unknown = "near-best", mechanics = 0.625,
    },
    search = {
      workUnits = 3000, stances = 5, threatCheck = false, strikeDirection = true,
    },
    prior = {family = {["cursor/strike"] = 1.86, hitscan = 0.22, parabolic = 1.7, placed = 0.94, ["walker/flyer"] = 0.7, ["fuse/bounce"] = 1.35, homing = 2.45, melee = 0.38}, item = {ClusterGrenade = 1.5, HomingMissile = 0.9, GasCanister = 1, Prod = 0.3}},
  },
  { -- level 4
    id = "cpu4", seed = "AIParams.CPU4", fitted = false,
    choice = {
      temperature = 0.28, styleMargin = 0,
    },
    weights = {
      attack = 2, damage = 0.04, kill = 200, wormValue = 1, wormVital = 5, wormExchange = 0.5, lastInTeam = 2,
      poisoned = 0.08, nearbyWorms = 0.02, distance = 0.1, ally = 3, nearbyTargets = 0.1, humans = 1.2,
      explosiveSecondary = 0.8, explosiveThreat = 2, strikeSecondary = 1, punchThroughLand = 10,
      multipleUse = 1.5, variety = 0.4, crate = 215, crateWeapon = 1, crateHealth = 1, crateHealthPoisoned = 3,
      crateUtility = 1, move = 2.5, moveIfNotMoved = 12, teleport = 1, retreatDefensive = 1, retreatOffensive = 0,
    },
    error = {
      projectile = 0.1, fuseScale = 0.25, direct = 0.05, directFirst = 0.005, strafeScale = 0.95, strike = 5, memoryGain = 1.5,
      memoryRadius = 200, walker = 0.05, rope = 0.05, flight = 0.05, mortarMaxAngle = 1.6,
    },
    movement = {
      jump = true, backflip = true, jumpError = 0.05, hopJump = 0, hopFlip = 12, ropeTaste = -6, walkBudget = 900, smallMove = 100, lateMoveSec = 20,
      reserveSec = 10, healthCrateBelow = 25, fallRisk = 0, flightLookAhead = 4,
    },
    pacing = {
      thinkMedianSec = 1.85, thinkSpread = 0.45, gapSec = 0.3, beforeFireSec = 0.5, turnShare = 0.4,
    },
    awareness = {
      hints = true, derived = true, unknown = "near-best", mechanics = 0.8125,
    },
    search = {
      workUnits = 3000, stances = 6, threatCheck = false, strikeDirection = true,
    },
    prior = {family = {["cursor/strike"] = 1.2, ["fuse/bounce"] = 1.6, hitscan = 0.5, melee = 2.28, parabolic = 1.3, placed = 0.87, ["walker/flyer"] = 0.95, homing = 2.34}, item = {ClusterGrenade = 1.2, HomingMissile = 0.8, GasCanister = 0.5, Prod = 0.3}},
  },
  { -- level 5
    id = "cpu5", seed = "AIParams.CPU5", fitted = false,
    choice = {
      temperature = 0.3, styleMargin = 0,
    },
    weights = {
      attack = 2, damage = 0.04, kill = 200, wormValue = 1, wormVital = 1000, wormExchange = 0.5, lastInTeam = 2,
      poisoned = 0.08, nearbyWorms = 0.02, distance = 0.1, ally = 3, nearbyTargets = 0, humans = 1.8,
      explosiveSecondary = 1, explosiveThreat = 4, strikeSecondary = 1, punchThroughLand = 10, multipleUse = 1.5,
      variety = 0.4, crate = 100, crateWeapon = 1, crateHealth = 1, crateHealthPoisoned = 3, crateUtility = 1,
      move = 2, moveIfNotMoved = 12, teleport = 1, retreatDefensive = 1, retreatOffensive = 0,
    },
    error = {
      projectile = 0.03, fuseScale = 1, direct = 0, directFirst = 0, strafeScale = 0.9, strike = 0, memoryGain = 1,
      memoryRadius = 200, walker = 0, rope = 0, flight = 0, mortarMaxAngle = 1.6,
    },
    movement = {
      jump = true, backflip = true, jumpError = 0, hopJump = 0, hopFlip = 12, ropeTaste = -6, walkBudget = 900, smallMove = 100, lateMoveSec = 20,
      reserveSec = 10, healthCrateBelow = 50, fallRisk = 0, flightLookAhead = 5,
    },
    pacing = {
      thinkMedianSec = 1.9, thinkSpread = 0.43, gapSec = 0.3, beforeFireSec = 0.2, turnShare = 0.4,
    },
    awareness = {
      hints = true, derived = true, unknown = "near-best", mechanics = 1,
    },
    search = {
      workUnits = 3000, stances = 6, threatCheck = false, strikeDirection = true,
    },
    prior = {family = {["cursor/strike"] = 1.76, ["fuse/bounce"] = 1.34, hitscan = 0.66, parabolic = 1.47, placed = 0.91, ["walker/flyer"] = 0.69, homing = 2.66, melee = 1.1}, item = {ClusterGrenade = 0.3, HomingMissile = 0.7, GasCanister = 0.5, Prod = 0.3}},
  },
  { -- level 6
    id = "god", seed = "AIParams.CPU5", fitted = false,
    choice = {
      temperature = 0, styleMargin = 0.05,
    },
    weights = {
      attack = 2, damage = 0.04, kill = 200, wormValue = 1, wormVital = 1000, wormExchange = 0.5, lastInTeam = 2,
      poisoned = 0.08, nearbyWorms = 0.02, distance = 0.1, ally = 3, nearbyTargets = 0, humans = 1.8,
      explosiveSecondary = 1, explosiveThreat = 4, strikeSecondary = 1, punchThroughLand = 10, multipleUse = 1.5,
      variety = 0, crate = 60000, crateWeapon = 1, crateHealth = 1, crateHealthPoisoned = 3, crateUtility = 1,
      move = 10, moveIfNotMoved = 0, teleport = 1, retreatDefensive = 1, retreatOffensive = 0,
    },
    error = {
      projectile = 0, fuseScale = 1, direct = 0, directFirst = 0, strafeScale = 0.9, strike = 0, memoryGain = 1,
      memoryRadius = 200, walker = 0, rope = 0, flight = 0, mortarMaxAngle = 1.6,
    },
    movement = {
      jump = true, backflip = true, jumpError = 0, hopJump = 0, hopFlip = 16, ropeTaste = 0, walkBudget = 1000, smallMove = 0, lateMoveSec = 20,
      reserveSec = 10, healthCrateBelow = 50, fallRisk = 0, flightLookAhead = 5,
    },
    pacing = {
      thinkMedianSec = 2, thinkSpread = 0.35, gapSec = 0.15, beforeFireSec = 0.1, turnShare = 0.4,
    },
    awareness = {
      hints = true, derived = true, unknown = "try-once", mechanics = 1,
    },
    search = {
      workUnits = 10000, stances = 12, threatCheck = true, strikeDirection = true,
    },
    prior = {family = {}, item = {}},
  },
}
