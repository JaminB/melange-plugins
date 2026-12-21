-- personas: the format of client/personas.lua, and a persona's style.
do
  PERSONAS.AXES = {"aggression", "caution", "patience", "melee", "novelty", "cruelty", "showmanship", "loyalty", "greed",
    "vengeance"}
  -- In the catalogue without a style of their own.
  PERSONAS.PLAIN = {random = true, neutral = true, companion = true}   -- companion: played from a phone (73_remote)

  function PERSONAS.check(data)
    local out, axis = {}, {}
    if type(data) ~= "table" then return {"personas: a table is needed"} end
    for _, a in ipairs(PERSONAS.AXES) do axis[a] = true end
    for id, style in pairs(data) do
      local name = "persona " .. tostring(id)
      if PERSONAS.PLAIN[id] then out[#out + 1] = name .. ": has no style" end
      if type(style) ~= "table" then
        out[#out + 1] = name .. ": a table is needed"
      else
        for _, a in ipairs(PERSONAS.AXES) do
          local v = style[a]
          if type(v) ~= "number" or not (v >= 0 and v <= 1) then out[#out + 1] = name .. "." .. a .. ": 0 to 1 is needed" end
        end
        for a in pairs(style) do
          if not axis[a] then out[#out + 1] = name .. "." .. tostring(a) .. ": unknown key" end
        end
      end
    end
    table.sort(out)
    return out
  end

  function PERSONAS.load(data)
    local out = PERSONAS.check(data)
    if #out > 0 then return false, out end
    PERSONAS.data = data
    return true, out
  end

  -- The style of a persona id; nil (no persona terms) for "neutral", an unresolved "random" and unknown ids.
  function PERSONAS.style(id) return PERSONAS.data and PERSONAS.data[id] end

  -- What a style's axes cannot say. WALK: the score's cost of walking, times this.
  PERSONAS.WALK = {navigator = 4, ["bene-gesserit"] = 0.5}
  local FAMILIES = {navigator = {["cursor/strike"] = true, homing = true, hitscan = true},
    ["bene-gesserit"] = {placed = true, ["turn utility"] = true}}
  local POISON = {kWeaponPoisonArrow = true, kWeaponGasCanister = true}

  -- Whether a persona favours an item (a KNOW item).
  function PERSONAS.likes(id, k)
    local h = k.hint
    if id == "fremen" then return POISON[k.name] or (h and (h.poison or h.dig)) and true or false end
    if id == "swordmaster" then return h and h.once and h.once.effect == "kill" or false end
    return FAMILIES[id] and FAMILIES[id][k.family] or false
  end

  local SPREAD, WORM = 0.08, 0.03      -- how far a team strays from its persona, and a worm from its team (deviations)
  local FEAR, RAGE, PRIDE = 0.25, 0.25, 0.3    -- what a mood of 100 adds to caution, aggression and showmanship

  local function clamp(x) return math.max(0, math.min(1, x)) end
  local function normal(r) return math.sqrt(-2 * math.log(1 - r())) * math.cos(2 * math.pi * r()) end

  -- One worm's own style: the persona's, with the team's and the worm's variation from the roster seed (the same every turn),
  -- then the mood (the sim's mood note). nil for a persona without a style.
  function PERSONAS.vector(id, seed, worm, mood)
    local base = PERSONAS.style(id)
    if not base then return nil end
    local team, own = RAND.new(RAND.seed(seed, id, "team")), RAND.new(RAND.seed(seed, id, "worm", worm))
    local out = {}
    for _, a in ipairs(PERSONAS.AXES) do out[a] = clamp(clamp(base[a] + SPREAD * normal(team)) + WORM * normal(own)) end
    if mood then
      out.caution = clamp(out.caution + FEAR * (mood.fear or 0) / 100)
      out.aggression = clamp(out.aggression + RAGE * (mood.rage or 0) / 100)
      out.showmanship = clamp(out.showmanship + PRIDE * (mood.pride or 0) / 100)
    end
    return out
  end

  -- What PLAN.decide needs of a computer team's worm: {persona, level, seed, style, mood}, from the sim's notes. nil: the team is
  -- not the computer's. The plan's own seed is the caller's (RAND.seed(seed, team, turn)).
  function PERSONAS.player(team, worm)
    local notes = wum.game.notes("mentat")
    local t, m = notes["team." .. team], notes["mood." .. team]
    if not t then return nil end
    -- A person's seat the computer took has no persona and no seed of the roster: it plays as `neutral`, with a seed that
    -- comes from its slot (the same on every machine, and in every match).
    local persona, seed = t.persona, t.seed or 0
    if persona == nil or persona == "" then persona = "neutral" end
    if t.taken and seed == 0 then seed = RAND.seed("seat", team) & 0xFFFFFF end
    return {persona = persona, level = t.level, seed = seed, taken = t.taken or false, style = PERSONAS.vector(persona, seed, worm, m),
      mood = m and m.target >= 0 and {target = m.target} or nil}
  end
end
