-- SKILL: how well and how fast a level's hand works: its aiming errors and its pauses. Every number comes from a RAND source
-- seeded with (roster seed, team, turn), so a turn can be repeated.
do
  -- The level tables hold the stock AI's ShotError* values. These turn one into a spread (a standard deviation): of the aim, in
  -- radians each way, and of the charge, as a share of a full one. Calibration fits them through the tables.
  SKILL.ANGLE, SKILL.POWER = 0.25, 0.25

  -- A normal number, cut at 3.5 deviations (which takes less than 0.2 % off the spread).
  function SKILL.normal(r)
    local x = math.sqrt(-2 * math.log(1 - r())) * math.cos(2 * math.pi * r())
    return math.max(-3.5, math.min(3.5, x))
  end

  -- The spread a level has with an item (PHYS.weapon): {angle (rad), power (share of a full charge)}.
  function SKILL.spread(lv, W)
    local e, v = lv.error, 0
    if W.class == "gun" then
      v = W.shots > 2 and e.direct or e.directFirst      -- a burst, or single shots
    elseif W.class == "payload" and (W.powered or W.basePower > 0.05) then
      v = e.projectile * ((W.onExpiry and e.fuseScale) or 1)     -- a timed item (grenade, dynamite): its own scale, calibrated to stock's S1 fuse
    end
    return {angle = v * SKILL.ANGLE, power = W.powered and v * SKILL.POWER or 0}
  end

  -- One shot's error: {yaw, pitch (rad), power (share), spread}.
  function SKILL.miss(lv, W, r)
    local s = SKILL.spread(lv, W)
    local yaw, pitch, power = SKILL.normal(r), SKILL.normal(r), SKILL.normal(r)
    return {yaw = s.angle * yaw, pitch = s.angle * pitch, power = s.power * power, spread = s}
  end

  -- A pause, in ms: lognormal round its median.
  function SKILL.pause(median, spread, r) return 1000 * median * math.exp(spread * SKILL.normal(r)) end

  -- The wait before a turn's first input, in ms of sim time: the level's sample, at most its share of the turn time.
  function SKILL.think(lv, r, turnMs)
    local p = lv.pacing
    local ms = SKILL.pause(p.thinkMedianSec, p.thinkSpread, r)
    if turnMs and turnMs > 0 then ms = math.min(ms, p.turnShare * turnMs) end
    return ms
  end
  function SKILL.gap(lv, r) return SKILL.pause(lv.pacing.gapSec, lv.pacing.thinkSpread, r) end
  function SKILL.beforeFire(lv, r) return SKILL.pause(lv.pacing.beforeFireSec, lv.pacing.thinkSpread, r) end
end
