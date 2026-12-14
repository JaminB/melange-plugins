-- levels: the format of client/levels.lua. LEVELS.FORMAT is the whole list of keys; a table with a key missing, of the
-- wrong type, out of range or unknown is refused, so a bad fit never reaches a match.
do
  local function num(lo, hi) return {t = "number", lo = lo, hi = hi} end
  local BOOL = {t = "boolean"}
  local W = num(0, 1e6)          -- a score weight
  local E = num(0, 10)           -- a family's error
  local S = num(0, 60)           -- seconds
  local U01 = num(0, 1)

  LEVELS.FORMAT = {
    choice = {temperature = num(0, 10), styleMargin = num(0, 0.5)},
    weights = {attack = W, damage = W, kill = W, wormValue = W, wormVital = W, wormExchange = W, lastInTeam = W,
      poisoned = W, nearbyWorms = W, distance = W, ally = num(1.5, 100), nearbyTargets = W, humans = W,
      explosiveSecondary = W, explosiveThreat = W, strikeSecondary = W, punchThroughLand = W, multipleUse = W,
      variety = W, crate = W, crateWeapon = W, crateHealth = W, crateHealthPoisoned = W, crateUtility = W, move = W,
      moveIfNotMoved = W, teleport = W, retreatDefensive = W, retreatOffensive = W},
    error = {projectile = E, fuseScale = num(0, 10), direct = E, directFirst = E, strafeScale = U01, strike = num(0, 500), memoryGain = E,
      memoryRadius = num(0, 10000), walker = E, rope = E, flight = E, mortarMaxAngle = num(0, 1.6)},
    movement = {jump = BOOL, backflip = BOOL, hopJump = num(-1000, 1000), hopFlip = num(-1000, 1000), ropeTaste = num(-1000, 1000), jumpError = U01, walkBudget = num(0, 10000), smallMove = num(0, 10000),
      lateMoveSec = S, reserveSec = S, healthCrateBelow = num(0, 1000), fallRisk = U01, flightLookAhead = num(0, 60)},
    pacing = {thinkMedianSec = S, thinkSpread = num(0, 3), gapSec = S, beforeFireSec = S, turnShare = U01},
    awareness = {hints = BOOL, derived = BOOL, unknown = {t = "string", of = {never = true, ["near-best"] = true,
      ["try-once"] = true}}, mechanics = U01},
    search = {workUnits = num(1, 1e6), stances = num(0, 40), threatCheck = BOOL, strikeDirection = BOOL},
  }
  local TOP = {id = "string", seed = "string", fitted = "boolean", prior = "table"}
  LEVELS.COUNT, LEVELS.GOD = 6, 6

  local function checkValue(v, rule, path, out)
    if type(v) ~= rule.t then
      out[#out + 1] = path .. ": a " .. rule.t .. " is needed"
    elseif rule.lo and not (v >= rule.lo and v <= rule.hi) then   -- also refuses NaN
      out[#out + 1] = path .. ": out of range"
    elseif rule.of and not rule.of[v] then
      out[#out + 1] = path .. ": unknown value"
    end
  end

  -- The problems of one level's table, as a list of texts (empty = fine).
  function LEVELS.check(t, name)
    local out = {}
    if type(t) ~= "table" then return {name .. ": a table is needed"} end
    for k, ty in pairs(TOP) do
      if type(t[k]) ~= ty then out[#out + 1] = name .. "." .. k .. ": a " .. ty .. " is needed" end
    end
    for k in pairs(t) do
      if not TOP[k] and not LEVELS.FORMAT[k] then out[#out + 1] = name .. "." .. tostring(k) .. ": unknown key" end
    end
    for g, keys in pairs(LEVELS.FORMAT) do
      local gp = name .. "." .. g
      if type(t[g]) ~= "table" then
        out[#out + 1] = gp .. ": a table is needed"
      else
        for k, rule in pairs(keys) do checkValue(t[g][k], rule, gp .. "." .. k, out) end
        for k in pairs(t[g]) do
          if not keys[k] then out[#out + 1] = gp .. "." .. tostring(k) .. ": unknown key" end
        end
      end
    end
    local prior = type(t.prior) == "table" and t.prior or {}
    for _, g in ipairs{"family", "item"} do
      if type(prior[g]) ~= "table" then
        out[#out + 1] = name .. ".prior." .. g .. ": a table is needed"
      else
        for k, v in pairs(prior[g]) do checkValue(v, num(0, 100), name .. ".prior." .. g .. "." .. tostring(k), out) end
      end
    end
    table.sort(out)
    return out
  end

  -- Takes the six tables; false and the problems when any is bad.
  function LEVELS.load(data)
    local out = {}
    if type(data) ~= "table" or #data ~= LEVELS.COUNT then return false, {"levels: 6 tables are needed"} end
    for i = 1, LEVELS.COUNT do
      for _, p in ipairs(LEVELS.check(data[i], "level " .. i)) do out[#out + 1] = p end
    end
    if #out > 0 then return false, out end
    LEVELS.data = data
    return true, out
  end

  -- The table of level 1..6 (6 = God), or nil.
  function LEVELS.get(level) return LEVELS.data and LEVELS.data[level] end
end
