-- kinds: what a player calls a match. Melange knows modes, and a mode may have built-in presets; a player knows "Kanly" in an
-- original and a melee version, "Sandworms" in four, and "Normal Worms" in the game's 18 styles. This groups them:
--   kind    = {id, title, blurb, vanilla, mod, versions = {...}}
--   version = {label, mode (a mode id), preset (one of its presets, or nil), internal (the game's own, listed last)}
-- Modes of one mod whose titles begin with the same words are one kind (spice.json has no key for it, and an older Melange
-- would refuse one).
do
  local NORMAL = "Normal Worms"
  local FIRST = {Standard = 1, Pro = 2, Beginner = 3}
  local INTERNAL = {ranked = true, multidestruction = true, quickgame = true, quickgamedemo = true}

  -- the game's own styles come without a title a player would read
  local STYLE = {Bng = "Bazooka and grenade", Allaction = "All action", Rootnshoot = "Rope and shoot", MegaPower = "Mega power",
    HolyGrail = "Holy grail", Thekitchensink = "The kitchen sink", MultiDestruction = "Multi destruction", QuickGame = "Quick game",
    QuickGameDemo = "Quick game, demo"}

  local function words(s)
    local out = {}
    for w in tostring(s):gmatch("%S+") do out[#out + 1] = w end
    return out
  end

  -- the words two titles begin with, as one string ("" when none)
  local function shared(a, b)
    local wa, wb, out = words(a), words(b), {}
    for i = 1, math.min(#wa, #wb) do
      if wa[i]:lower() ~= wb[i]:lower() then break end
      out[i] = wa[i]
    end
    return table.concat(out, " ")
  end

  local function internal(m)
    local t = tostring(m.title or ""):lower():gsub("[^%a]", "")
    local id = tostring(m.id):lower():match("([%w]+)$") or ""
    return INTERNAL[t] == true or INTERNAL[id] == true
  end

  local function build(modes)
    local out, normal = {}, nil
    for _, m in ipairs(modes) do
      if m.kind == "vanilla" then
        if not normal then
          normal = {id = "normal", title = NORMAL, vanilla = true, modes = {}}
          out[#out + 1] = normal
        end
        normal.modes[#normal.modes + 1] = m
      else
        local title, into = tostring(m.title or m.id), nil
        for _, k in ipairs(out) do
          if m.mod and k.mod == m.mod then
            local common = shared(k.title, title)
            if common ~= "" then
              k.title, into = common, k
              break
            end
          end
        end
        if not into then
          into = {id = m.id, title = title, mod = m.mod, modes = {}}
          out[#out + 1] = into
        end
        into.modes[#into.modes + 1] = m
      end
    end
    for _, k in ipairs(out) do
      k.versions = {}
      for i, m in ipairs(k.modes) do
        local label = tostring(m.title or m.id)
        if k.vanilla then label = STYLE[label] or label end
        if not k.vanilla then
          label = label:sub(#k.title + 1):match("^%s*(.-)%s*$")
          if label == "" then label = "Original" end
        end
        k.versions[#k.versions + 1] = {label = label, mode = m.id, internal = k.vanilla and internal(m) or nil, at = i}
        for _, p in ipairs(type(m.presets) == "table" and m.presets or {}) do
          if not ST.presetIsOriginal(m, p) then
            local pl = tostring(p.label or p.id)
            k.versions[#k.versions + 1] = {label = #k.modes > 1 and (label .. ", " .. pl) or pl, mode = m.id, preset = p.id, at = i}
          end
        end
      end
      if k.vanilla then
        local function rank(v) return v.internal and 100 or FIRST[v.label] or 50 end
        table.sort(k.versions, function(a, b)
          if rank(a) ~= rank(b) then return rank(a) < rank(b) end
          return a.at < b.at
        end)
        k.blurb = string.format("The game as it comes, in any of its own %d styles.", #k.versions)
      else
        k.blurb = k.modes[1].blurb or ""
      end
    end
    return out
  end

  local cache, cacheFor = nil, nil

  function ST.kinds()
    local r = ST.registry()
    if not r then return {} end
    if cacheFor ~= r then cache, cacheFor = build(r.modes), r end
    return cache
  end

  -- The kind and the version a document plays, or nil for a mode that is not installed here. (Asked several times a frame:
  -- kept per document.)
  local of = setmetatable({}, {__mode = "k"})
  function ST.kindOf(d)
    if type(d) ~= "table" then return nil end
    local kinds = ST.kinds()
    local hit = of[d]
    if hit and hit.kinds == kinds and hit.mode == d.mode then return hit[1], hit[2] end
    local pid = ST.versionPreset(d)
    for _, k in ipairs(kinds) do
      for _, v in ipairs(k.versions) do
        if v.mode == d.mode and v.preset == pid then
          of[d] = {k, v, kinds = kinds, mode = d.mode}
          return k, v
        end
      end
    end
    return nil
  end

  -- "Kanly", "Kanly, Melee", "Normal Worms, Standard": how every sentence names a match.
  function ST.matchName(d)
    local k, v = ST.kindOf(d)
    if not k then
      local m = type(d) == "table" and ST.mode(d.mode)
      return m and m.title or tostring(type(d) == "table" and d.mode or "?")
    end
    return v.label == "Original" and k.title or (k.title .. ", " .. v.label)
  end
end
