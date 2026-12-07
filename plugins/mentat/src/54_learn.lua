-- learn: how much better or worse a plugin's weapon does than its numbers say. Every machine sees every shot: at each blast the
-- damage is predicted from the weapon's descriptor and the worms' distances, and at the next turn start (damage is dealt at
-- the turn end) it is compared with the health the worms lost. The result is a multiplier on the item's VALUE, 0.5 to 1.5,
-- from 3 samples on. It never touches a physics constant, and a stock item always keeps its calibrated value.
--
-- wum.storage "learn" = {["weapon@mod@version"] = {n, m = the damage ratio, rn, r = the crater radius ratio}}. The numbers
-- of another version of the same weapon are dropped.
do
  local ALPHA, MIN_N, LO, HI, MIN_PREDICTED = 0.25, 3, 0.5, 1.5, 5

  -- Test switches, which count only in a test run: off (learn nothing, and use nothing learned), reset (clear the store at
  -- each match start), scale (a deliberately wrong prediction).
  local test = {}
  local function switches() return U.testing() and test or {} end

  local store
  local function load()
    if not store then
      local t = wum.storage and wum.storage.get("learn")
      store = type(t) == "table" and t or {}
    end
    return store
  end
  local function save()
    if wum.storage then wum.storage.set("learn", store) end
  end

  local function clamp(v) return math.max(LO, math.min(HI, v)) end

  function LEARN.key(k) return k.name .. "@" .. k.mod .. "@" .. k.version end

  -- Drops what was learned about other versions of these items.
  function LEARN.bind(items)
    local s, changed = load(), false
    for key in pairs(s) do
      local name, mod = key:match("^([^@]+)@([^@]+)@")
      local k = name and items[name]
      if not name or (k and k.learnable and k.mod == mod and LEARN.key(k) ~= key) then
        s[key] = nil
        changed = true
      end
    end
    if changed then save() end
  end

  function LEARN.reset()
    store = {}
    save()
  end

  local function learned(k, count, value)
    if not k.learnable or switches().off then return 1 end
    local e = load()[LEARN.key(k)]
    if type(e) ~= "table" or (e[count] or 0) < MIN_N then return 1 end
    return clamp(e[value])
  end

  -- The multiplier for an item's value: 1 for a stock item, until there are enough samples, and while learning is off.
  function LEARN.multiplier(k) return learned(k, "n", "m") end
  -- The same for the size of its crater.
  function LEARN.radius(k) return learned(k, "rn", "r") end

  local function average(k, count, value, ratio)
    if not k.learnable then return nil, "stock" end
    if switches().off then return nil, "off" end
    local s, key = load(), LEARN.key(k)
    local e = type(s[key]) == "table" and s[key] or {n = 0, m = 1, rn = 0, r = 1}
    s[key] = e
    e[count] = e[count] + 1
    e[value] = e[value] + ALPHA * (clamp(ratio) - e[value])
    save()
    return e[value]
  end

  -- One shot's outcome. Returns the new average, or nil and why it does not count ("stock", "off", "small").
  function LEARN.sample(k, predicted, observed)
    if predicted < MIN_PREDICTED then return nil, "small" end
    return average(k, "n", "m", observed / predicted)
  end
  function LEARN.sampleRadius(k, predicted, observed)
    if predicted < 1 then return nil, "small" end
    return average(k, "rn", "r", observed / predicted)
  end

  -- A blast's damage to a worm, from the engine's explosion handler (0x5ae4f0): full up to 10 units, then linear to zero 10
  -- units past the radius, times 1.2 and cut at the full damage; at least 1.
  function LEARN.blast(damage, radius, dist)
    local d = math.max(0, dist - 10)
    if not damage or not radius or damage <= 0 or d >= radius then return 0 end
    return math.max(1, damage * math.min(1, (radius - d) * 1.2 / radius))
  end

  -- ------------------------------------------------------------ watching the shots
  -- One record per turn, from its start: a point-blank shell bursts before Weapon.Fired is sent.
  local shot
  LEARN.stats = {}     -- name -> {shots, samples, predicted, observed, hurt, why}: the last shot's numbers, and why not counted

  local function alive()
    local out = {}
    for _, w in ipairs(wum.game.worms() or {}) do
      if w.alive then out[w.slot] = w end
    end
    return out
  end

  local function open()
    shot = {hp = {}, predicted = {}, touched = {}, bomblets = 0}
    for slot, w in pairs(alive()) do
      if not w.poisoned then shot.hp[slot] = w.health end    -- poison takes its own share at the turn end
    end
  end

  -- The item in the active worm's hands, if its damage can be told, and the worm's slot.
  local function held(worms)
    local w = worms[wum.game.activeWorm() or -1]
    local name = w and KNOW.held(w)
    local k = name and KNOW.get(name)
    if k and k.desc and k.desc.damage then return k, w.slot end
  end

  local function fired()
    local k, by = held(alive())
    if not shot or not k then return end
    if shot.k and shot.k ~= k then shot.mixed = true end    -- two weapons in one turn: whose damage it was cannot be told
    shot.k = shot.k or k
    if shot.by then return end
    shot.by = by
    local st = LEARN.stats[k.name] or {shots = 0, samples = 0}
    LEARN.stats[k.name] = st
    st.shots = st.shots + 1
    shot.stats = st
  end

  local function near(a, b) return a and b and math.abs(a - b) <= 0.02 * math.max(a, b, 1) end

  local function dist(w, x, y, z)
    local dx, dy, dz = w.pos.x - x, w.pos.y - y, w.pos.z - z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
  end

  local function predict(damage, radius, x, y, z, worms)
    for slot, w in pairs(worms) do
      local v = LEARN.blast(damage, radius, dist(w, x, y, z))
      if v > 0 then shot.predicted[slot] = (shot.predicted[slot] or 0) + v end
    end
  end

  -- Every blast of the turn. The weapon's own first one is what its numbers promise, with the extra bursts its hints
  -- name; bomblets count where they go off. Any other blast (a script's, a mine's) only marks whom it may have hurt.
  local function exploded(e)
    if not shot or type(e.damageEpicentre) ~= "table" then return end
    local x, y, z = e.damageEpicentre[1], e.damageEpicentre[2], e.damageEpicentre[3]
    local worms = alive()
    for slot, w in pairs(worms) do
      if dist(w, x, y, z) < (e.wormDamageRadius or 0) + 10 then shot.touched[slot] = true end
    end
    local k = shot.k or held(worms)
    if not k then return end
    local dmg = k.desc.damage
    local b = dmg.bomblet and dmg.bomblet.damage
    if not shot.first and near(e.wormDamageRadius, dmg.radius) then
      shot.first, shot.k = true, k
      predict(dmg.worm, dmg.radius, x, y, z, worms)
      for _, o in ipairs(k.hint and k.hint.extraBursts or {}) do
        predict(dmg.worm, dmg.radius, x + o[1], y + o[2], z + o[3], worms)
      end
    elseif b and shot.bomblets < dmg.bomblets and near(e.wormDamageRadius, b.radius) then
      shot.bomblets = shot.bomblets + 1
      predict(b.worm, b.radius, x, y, z, worms)
    end
  end

  -- The turn's first crater. (Carving tools make land shapes too, but a melee item has no crater to compare.)
  local function newShape(e)
    if shot and not shot.crater then shot.crater = e.radius end
  end

  -- Worm.Damaged names no worm on the client: it only tells that something was hurt.
  local function damaged()
    if shot then shot.hurt = true end
  end

  -- The shot is over: what it was to do against what it did.
  local function settle(s)
    local st, dmg = s.stats, s.k.desc.damage
    if s.mixed then
      st.why = "mixed"
      return
    end
    local now, predicted, observed = alive(), 0, 0
    for slot, hp in pairs(s.hp) do
      local w = now[slot]
      local lost = hp - (w and w.health or 0)
      local p = s.predicted[slot] or 0
      if s.k.aim == "melee" then
        -- a hit is a worm that lost health; a miss says nothing of the weapon, and a death may be the fall or an execution
        if slot ~= s.by and w and lost > 0 and not dmg.percent then
          predicted, observed = predicted + math.min(dmg.worm or 0, hp), observed + lost
        end
      elseif p > 0 or s.touched[slot] then
        if w then
          predicted, observed = predicted + math.min(p, hp), observed + math.max(0, lost)
        elseif p >= hp then
          predicted, observed = predicted + hp, observed + hp
        end                                              -- died of more than the blast (drowned): says nothing
      end
    end
    predicted = predicted * (switches().scale or 1)
    if s.crater and dmg.land then LEARN.sampleRadius(s.k, dmg.land, s.crater) end
    st.predicted, st.observed, st.hurt = predicted, observed, s.hurt or false
    local m, why = LEARN.sample(s.k, predicted, observed)
    st.why = why
    if m then
      st.samples = st.samples + 1
      U.log("debug", string.format("learned %s: predicted %.0f, observed %.0f, average %.3f", LEARN.key(s.k), predicted,
        observed, m))
    end
  end

  U.on("Weapon.Fired", fired)
  U.on("Explosion", exploded)
  U.on("Land.NewShape", newShape)
  U.on("Worm.Damaged", damaged)
  U.on("melange.turn", function()
    local ui = wum.game.ui and wum.game.ui()
    if shot and shot.by then settle(shot) end
    shot = nil
    if not (ui and ui.attract) then open() end
  end)
  U.on("melange.match.end", function() shot = nil end)
  U.on("melange.match.start", function()
    shot = nil
    local t = switches()
    if t.reset then LEARN.reset() end
    if t.off or t.reset or t.scale then
      U.log("info", string.format("learning (test): %s, store %s, predictions x%g", t.off and "off" or "on",
        t.reset and "reset" or "kept", t.scale or 1))
    end
  end)

  -- For test runs, through the mod's environment (pt lua --mod mentat). Without a test run they do nothing.
  --   MENTAT_TEST.learning{off = true, reset = true}   set the switches (calibration and bench runs); true when they count
  --   MENTAT_TEST.knowledge(), MENTAT_TEST.learned()   KNOW.dump(), and the store with the shots seen
  MENTAT_TEST = MENTAT_TEST or {}
  function MENTAT_TEST.learning(t)
    if not U.testing() then return false end
    test = {off = t.off, reset = t.reset, scale = t.scale}
    return true
  end
  function MENTAT_TEST.knowledge() return U.testing() and KNOW.dump() or nil end
  function MENTAT_TEST.learned() return U.testing() and {store = load(), stats = LEARN.stats} or nil end
end
