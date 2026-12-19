-- knowledge: one item per weapon of the match, built at its first turn (every mod has set its values by then).
--
-- KNOW.items[name] = {
--   name, id, key, cell, recipe    from the stock table; a clone has its own name, key and cell, and its base's id and recipe
--   base, clone, mod, version      a clone's base container and the mod it comes from (a stock item: its own name, false)
--   share                          the item it counts as in the calibrated weapon mix: its base's key
--   family, aim                    family: its base's. aim: from its own fields, so a clone can differ from its base
--   layer, confidence              "hint"/"hinted", "adapter"/"adapted", "derived"/"derived" (a clone's own fields),
--                                  "derived"/"calibrated" (a stock item), "base"/"base" (its fields cannot be read),
--                                  "unknown"/"none" (no executor can operate it: never chosen)
--   hint, hintMod                  the ai-block entry that applies, and whose it is
--   desc, baseDesc                 what its fields say (KNOW.describe), and what its base's say
--   taken                          the clone that holds its panel cell, so it cannot be picked
--   learnable                      its value may be learned: a clone, or a stock item a plugin's hints describe
-- }
do
  local BASE = "LaunchDelay PostLaunchDelay CanBeFiredWhenWormMoving CanBeUsedWhenTailNailed RetreatTimeOverride"
  local PAYLOAD = [[IsAimedWeapon IsPoweredWeapon IsTargetingWeapon IsControlledBomber IsBomberWeapon IsDirectionalWeapon
    IsHoming IsLowGravity IsLaunchedFromWorm HasAdjustableFuse HasAdjustableBounce HasAdjustableHerd IsAffectedByGravity
    IsAffectedByWind EndTurnImmediate Radius BasePower MaxPower MinTerminalVelocity MaxTerminalVelocity
    LogicalLaunchZOffset LogicalLaunchYOffset InterPayloadDelay MinAimAngle MaxAimAngle DetonatesOnLandImpact
    DetonatesOnExpiry DetonatesOnObjectImpact DetonatesOnWormImpact DetonatesAtRest DetonatesOnFirePress
    DetonatesWhenCantJump WormDamageMagnitude ImpulseMagnitude WormDamageRadius LandDamageRadius ImpulseRadius
    ImpulseOffset Mass WormImpactDamage TangentialMinBounceDamping ParallelMinBounceDamping TangentialMaxBounceDamping
    ParallelMaxBounceDamping SkimsOnWater MinSpeedForSkim MaxAngleForSkim SinkDepth NumStrikeBombs NumBomblets
    BombletMaxConeAngle BombletMaxSpeed BombletMinSpeed BombletWeaponName StartsArmed ArmOnImpact ArmingCourtesyTime
    PreDetonationTime ArmingRadius LifeTime]]
  local FIELDS = {
    Base = "",
    Payload = PAYLOAD,
    HomingPayload = PAYLOAD .. [[ Stage1Duration Stage2Duration Stage3Duration MaxHomingSpeed HomingAcceleration AvoidsLand
      VerticalLandAvoidanceDistance ForwardLandAvoidanceDistance VerticalLandAvoidanceForce ForwardLandAvoidanceForce]],
    JumpingPayload = PAYLOAD .. [[ SmallJumpHorizontalSpeed SmallJumpMinVerticalSpeed SmallJumpMaxVerticalSpeed
      BigJumpHorizontalSpeed BigJumpMinVerticalSpeed BigJumpMaxVerticalSpeed MaxDrop ReturnProbability
      MinTimeForSafeJump]],
    FlyingPayload = PAYLOAD .. [[ MaxPitchSpeed PitchAcceleration Inertia MaxYawSpeed YawAcceleration MaxRollSpeed
      RollAcceleration FlyingSpeed MaxWorldYawSpeed BlendTowardsHorizontal BlendTowardsVertical]],
    Melee = [[IsAimedWeapon DamageIsPercentage WormIsWeapon InstantKill Radius MinAimAngle MaxAimAngle LogicalLaunchYOffset
      WormDamageMagnitude LandDamageMagnitude ImpulseMagnitude]],
    Gun = [[IsAimedWeapon IsAffectedByGravity IsAffectedByWind bCanDamageLand bCanMoveBetweenShots DamageIsPercentage Sniper
      NumberOfBullets DischargeTime Range Accuracy WormDamageMagnitude WormPoisonMagnitude LandDamageMagnitude
      ImpulseMagnitude BulletRadius MinAimAngle MaxAimAngle WormDamageRadius LandDamageRadius ImpulseRadius
      LogicalLaunchYOffset]],
    SentryGun = [[ShotImpulseMagnitude ShotImpulseRadius ShotLandDamageRadius ShotWormDamageMagnitude ShotWormDamageRadius
      DeathWormDamageMagnitude DeathWormDamageRadius DeathLandDamageRadius MinWeaponRange MaxWeaponRange CollisionRadius
      WeaponHealth]],
  }
  for class, text in pairs(FIELDS) do
    local list = {}
    for f in (BASE .. " " .. text):gmatch("%S+") do list[#list + 1] = f end
    FIELDS[class] = list
  end

  local STOCK = ARSENAL_DATA
  KNOW.STOCK, KNOW.FIELDS = STOCK, FIELDS
  local byId, operable = {}, {}      -- operable: the aim classes of the stock items, which the executors can play
  for name, s in pairs(STOCK) do
    byId[s.id] = name
    if s.aim then operable[s.aim] = true end
  end

  -- ------------------------------------------------------------ layer 1: the fields
  -- As Melange's arsenal census derives it (core tools/re-arsenal/census.py, aim_class).
  local function aimClass(class, f)
    if class == "Base" then return nil end
    if class == "Melee" then return "melee" end
    if class == "Gun" then return "hitscan" end
    if f.IsTargetingWeapon then return f.IsHoming and "homing" or f.IsBomberWeapon and "target-line" or "target-point" end
    if class == "JumpingPayload" then return "walker" end
    if class == "FlyingPayload" then return "flyer" end
    if f.IsAimedWeapon then return f.IsPoweredWeapon and "parabolic" or "fixed-throw" end
    return "placed"
  end

  -- The descriptor of a container, or nil when it cannot be read: {class, aim, fields = every field read, turn, damage, and
  -- by class ballistics + fuse + detonate, melee, gun or sentry}. class: its base's. depth: levels of bomblets to follow.
  function KNOW.describe(name, class, depth)
    local w = wum.game and wum.game.weapon and wum.game.weapon(name)
    if not w or not FIELDS[class] then return nil end
    local f = {}
    for _, field in ipairs(FIELDS[class]) do f[field] = w:get(field) end
    local d = {class = class, fields = f, aim = aimClass(class, f)}
    d.turn = {endsTurn = f.EndTurnImmediate, retreatMs = f.RetreatTimeOverride, launchMs = f.LaunchDelay,
      postLaunchMs = f.PostLaunchDelay, whileMoving = f.CanBeFiredWhenWormMoving, whenNailed = f.CanBeUsedWhenTailNailed}
    if class == "Melee" then
      d.damage = {worm = f.WormDamageMagnitude, percent = f.DamageIsPercentage, kill = f.InstantKill,
        impulse = f.ImpulseMagnitude}
      d.melee = {reach = f.Radius, minAim = f.MinAimAngle, maxAim = f.MaxAimAngle}
    elseif class == "Gun" then
      d.damage = {worm = f.WormDamageMagnitude, percent = f.DamageIsPercentage, poison = f.WormPoisonMagnitude,
        radius = f.WormDamageRadius, land = f.LandDamageRadius, impulse = f.ImpulseMagnitude,
        impulseRadius = f.ImpulseRadius}
      d.gun = {shots = f.NumberOfBullets, range = f.Range, accuracy = f.Accuracy, sniper = f.Sniper,
        minAim = f.MinAimAngle, maxAim = f.MaxAimAngle, launchY = f.LogicalLaunchYOffset}
    elseif class == "SentryGun" then
      d.damage = {worm = f.ShotWormDamageMagnitude, radius = f.ShotWormDamageRadius, impulse = f.ShotImpulseMagnitude}
      d.sentry = {minRange = f.MinWeaponRange, maxRange = f.MaxWeaponRange, health = f.WeaponHealth}
    elseif class ~= "Base" then
      d.ballistics = {basePower = f.BasePower, maxPower = f.MaxPower, powered = f.IsPoweredWeapon,
        gravity = f.IsLowGravity and "Gravity.Slow" or "Gravity", gravityOn = f.IsAffectedByGravity,
        wind = f.IsAffectedByWind, mass = f.Mass, radius = f.Radius, launchY = f.LogicalLaunchYOffset,
        launchZ = f.LogicalLaunchZOffset, minAim = f.MinAimAngle, maxAim = f.MaxAimAngle,
        minSpeed = f.MinTerminalVelocity, maxSpeed = f.MaxTerminalVelocity}
      d.fuse = {lifeMs = f.LifeTime, preMs = f.PreDetonationTime, adjustable = f.HasAdjustableFuse,
        bounce = f.HasAdjustableBounce, herd = f.HasAdjustableHerd}
      d.detonate = {land = f.DetonatesOnLandImpact, worm = f.DetonatesOnWormImpact, object = f.DetonatesOnObjectImpact,
        expiry = f.DetonatesOnExpiry, rest = f.DetonatesAtRest, press = f.DetonatesOnFirePress,
        stuck = f.DetonatesWhenCantJump}
      d.damage = {worm = f.WormDamageMagnitude, radius = f.WormDamageRadius, land = f.LandDamageRadius,
        impulse = f.ImpulseMagnitude, impulseRadius = f.ImpulseRadius, impact = f.WormImpactDamage,
        strikes = f.NumStrikeBombs, bomblets = f.NumBomblets}
      local b = f.BombletWeaponName
      depth = depth or 2
      if (f.NumBomblets or 0) > 0 and type(b) == "string" and b ~= "" and depth > 0 then
        d.damage.bomblet = KNOW.describe(b, "Payload", depth - 1)
      end
    end
    return d
  end

  -- ------------------------------------------------------------ the mods: layer 2 and the adapters
  local function enabledMods()
    local ok, reg = pcall(wum.rules.registry)
    local out = {}
    for _, m in ipairs(ok and type(reg) == "table" and type(reg.mods) == "table" and reg.mods or {}) do
      if m.enabled then out[#out + 1] = m end
    end
    return out
  end

  -- A hint comes inside the plugin itself, so it always fits the running version. The clone's own mod speaks first.
  local function findHint(name, owner, mods)
    local hint, mod
    for _, m in ipairs(mods) do
      local ai = m.ai
      local h = type(ai) == "table" and ai.version == 1 and type(ai.weapons) == "table" and ai.weapons[name]
      if h and (not hint or m.id == owner) then hint, mod = h, m end
    end
    return hint, mod
  end

  local function findAdapter(name, owner, mods)
    for _, m in ipairs(mods) do
      local a = m.id == owner and ADAPT.get(m.id, m.version)
      if a and a.weapons[name] then return a.weapons[name], m end
    end
  end

  -- ------------------------------------------------------------ the items
  local function resolve(k, mods)
    local stock = STOCK[k.base]
    if stock then
      k.id, k.recipe, k.share, k.family, k.aim = stock.id, stock.recipe, stock.key, stock.family, stock.aim
      k.desc = KNOW.describe(k.name, stock.class)
      k.baseDesc = k.clone and KNOW.describe(k.base, stock.class) or k.desc
      if k.desc then k.aim = k.desc.aim end
    end
    for _, m in ipairs(mods) do
      if m.id == k.mod then k.version = m.version end
    end
    if not k.family or (k.aim and not operable[k.aim]) then
      k.layer, k.confidence, k.learnable = "unknown", "none", false
      return k
    end
    local hint, mod = findHint(k.name, k.mod, mods)
    if hint then
      k.layer, k.confidence = "hint", "hinted"
    else
      hint, mod = findAdapter(k.name, k.mod, mods)
      if hint then k.layer, k.confidence = "adapter", "adapted" end
    end
    if hint then
      k.hint, k.hintMod = hint, mod.id
      if not k.clone then k.mod, k.version = mod.id, mod.version end
    elseif k.desc then
      k.layer, k.confidence = "derived", k.clone and "derived" or "calibrated"
    else
      k.layer, k.confidence = "base", "base"
    end
    k.desc = k.desc or k.baseDesc
    k.learnable = k.mod ~= nil and k.version ~= nil
    return k
  end

  -- Reads every weapon of the match. Returns the items by name.
  function KNOW.build()
    local mods, items, order = enabledMods(), {}, {}
    local function add(k)
      if items[k.name] then return end
      items[k.name] = resolve(k, mods)
      order[#order + 1] = k.name
    end
    for name, s in pairs(STOCK) do
      if s.cell then add{name = name, key = s.key, cell = s.cell, base = name, clone = false} end
    end
    local ok, rows = pcall(wum.rules.weapons)
    for _, r in ipairs(ok and type(rows) == "table" and rows or {}) do
      for _, c in ipairs(r.clones or {}) do
        if wum.game.weapon and wum.game.weapon(c.name) then   -- declared, and live in this match
          add{name = c.name, key = c.title, cell = c.cell, base = r.container, clone = true, mod = c.mod}
        end
      end
    end
    for _, k in pairs(items) do
      for _, o in pairs(items) do
        if k.clone and not o.clone and o.cell == k.cell then o.taken = k.name end
      end
    end
    table.sort(order)
    KNOW.items, KNOW.order = items, order
    LEARN.bind(items)
    return items
  end

  -- The item of a weapon by name (building the knowledge if needed), or nil.
  function KNOW.get(name)
    if not KNOW.items then KNOW.build() end
    return KNOW.items[name]
  end

  -- The name of the weapon a wum.game.worms() row holds, or nil.
  function KNOW.held(worm) return worm.clone or byId[worm.weapon] end

  -- ------------------------------------------------------------ what a level may do with it (aw: its awareness table)
  -- The numbers a level plans with: CPU 1 and 2 take a clone for its base.
  function KNOW.desc(k, aw)
    if k.clone and not aw.derived then return k.baseDesc end
    return k.desc
  end

  KNOW.NEAR, KNOW.TRY = 0.9, 0.5
  local tried = {}

  -- The value a plan with this item counts for, or nil when the level must not choose it. value: the plan's own value (with
  -- LEARN.multiplier in it). best: the best plan's value among the items the level knows.
  -- The "try-once" level (God) knows everything, and gives each clone nobody described one try: from half the best plan's
  -- value up it counts as the best plan, no more, and the second result is "try" (it wins that tie; then KNOW.markTried).
  function KNOW.judge(k, aw, value, best)
    if k.layer == "unknown" then return nil end
    if not k.clone or (k.hint and aw.hints) then return value end
    if aw.unknown == "try-once" then
      if not tried[k.name] and value >= KNOW.TRY * best then return best, "try" end
      return value
    end
    if aw.unknown == "near-best" and (k.aim == "parabolic" or k.aim == "melee") and value >= KNOW.NEAR * best then
      return value
    end
    return nil
  end

  function KNOW.markTried(name) tried[name] = true end

  -- A live fact by its note name ("kindjal.execUsed"): the plugin's note, else what its adapter has read.
  function KNOW.fact(name)
    local mod, key = name:match("^([^.]+)%.(.+)$")
    if not mod then return nil end
    local notes = wum.game.notes and wum.game.notes(mod)
    local v = notes and notes[key]
    if v ~= nil then return v end
    return ADAPT.fact(name)
  end

  -- Whether a once-per-team effect (the Grave Spade's execution) is still to come for a team. false: it has none, or used it.
  function KNOW.onceLeft(k, team)
    local once = k.hint and k.hint.once
    if not once or once.per ~= "team" then return false end
    local used = once.note and KNOW.fact(once.note)
    return not (type(used) == "table" and used["t" .. team])
  end

  -- A plain list for the log and for tests, in name order.
  function KNOW.dump()
    if not KNOW.items then KNOW.build() end
    local out = {}
    for i, name in ipairs(KNOW.order) do
      local k = KNOW.items[name]
      out[i] = {name = name, id = k.id, cell = k.cell, base = k.base, clone = k.clone, mod = k.mod, version = k.version,
        family = k.family, aim = k.aim, share = k.share, layer = k.layer, confidence = k.confidence, hintMod = k.hintMod,
        taken = k.taken, learnable = k.learnable, multiplier = LEARN.multiplier(k), fields = k.desc and k.desc.fields}
    end
    return out
  end

  local function summary()
    local n, parts = {}, {}
    for _, k in pairs(KNOW.items) do n[k.confidence] = (n[k.confidence] or 0) + 1 end
    for c, v in pairs(n) do parts[#parts + 1] = v .. " " .. c end
    table.sort(parts)
    return string.format("knowledge: %d items (%s)", #KNOW.order, table.concat(parts, ", "))
  end

  local function forget() KNOW.items, KNOW.order, tried = nil, nil, {} end
  U.on("melange.match.start", forget)
  U.on("melange.match.end", forget)
  U.on("melange.turn", function(e)
    if KNOW.items and e.index ~= 1 then return end    -- at turn 1 always: a call before it may have read too early
    KNOW.build()
    U.log("info", summary())
  end)
end
