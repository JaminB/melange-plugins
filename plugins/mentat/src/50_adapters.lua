-- adapters: what Mentat knows about plugins that do not (yet) describe themselves with a spice.json "ai" block and notes.
-- An adapter holds hints in the ai block's own form, and reads the plugin's messages into facts named like notes
-- ("kindjal.execUsed"). It counts for the version it was written against and every other of the same major.
do
  local facts = {}

  local function split(s, sep)
    local out = {}
    for part in (s .. sep):gmatch("(.-)%" .. sep) do out[#out + 1] = part end
    return out
  end

  local function int(s) return math.tointeger(tonumber(s or "")) end

  local function numbers(s)
    local out = {}
    for _, p in ipairs(split(s, ",")) do out[#out + 1] = int(p) end
    return out
  end

  local function teamOf(slot)
    for _, w in ipairs(wum.game.worms() or {}) do
      if w.slot == slot then return w.team end
    end
  end

  -- Kindjal.Spade "x,attacker,victim,...": a team's once-a-match execution starts; "c,...": the head is off; "a,...": it
  -- was aborted, and the team keeps its execution unless the head was already off.
  local chopped = false
  local function spade(text)
    local f = split(text, ",")
    local kind = f[1]
    if kind == "c" then chopped = true end
    local team = (kind == "x" or kind == "a") and teamOf(int(f[2]))
    if not team then return end
    local used = facts["kindjal.execUsed"] or {}
    facts["kindjal.execUsed"] = used
    if kind == "x" then
      chopped = false
      used["t" .. team] = true
    elseif not chopped then
      used["t" .. team] = nil
    end
  end

  -- Sandtide.Line "lineY|minY|maxY|teamClockMs|roundMs|phase".
  local function line(text)
    local f = split(text, "|")
    local y = tonumber(f[1])
    if not y then return end
    facts["sandtide.line"] = {y = y, minY = tonumber(f[2]), maxY = tonumber(f[3]), phase = int(f[6])}
  end

  -- Sandtide.Clock "v1|active|c0,c1,...|flags|tick|full". A later wire version is not read: its fields may differ.
  local function clock(text)
    local f = split(text, "|")
    if f[1] ~= "v1" then return end
    local flags, ms, empty, cursed = int(f[4]) or 0, {}, {}, {}
    for i, v in ipairs(numbers(f[3] or "")) do
      local t = "t" .. (i - 1)
      if v >= 0 then
        ms[t] = v
        empty[t] = (flags >> (2 * i - 2)) & 1 == 1 or nil
        cursed[t] = (flags >> (2 * i - 1)) & 1 == 1 or nil
      end
    end
    local active = int(f[2])
    facts["sandtide.clock"] = {active = active and active >= 0 and active or nil, ms = ms, empty = empty, cursed = cursed,
      tick = int(f[5]), full = int(f[6])}
  end

  -- The slots under the curse, and those that broke out with their walk and jump scales. Sandtide.State has all of it at
  -- every turn start; Sandtide.Curse ("slots|hold|...") and Sandtide.Break's "t,id,slot,..." (free now) keep it current.
  local function curses()
    local c = facts["sandtide.curse"] or {cursed = {}, freed = {}}
    facts["sandtide.curse"] = c
    return c
  end
  local function state(text)
    local c = {cursed = {}, freed = {}}
    for _, part in ipairs(split(text, "|")) do
      local k, v = part:match("^(%a+)=(.*)$")
      if k == "cursed" then
        for _, s in ipairs(numbers(v)) do c.cursed["s" .. s] = true end
      elseif k == "freed" then
        for _, e in ipairs(split(v, ",")) do
          local s, walk, jump = e:match("^(%d+):(%d+):(%d+)$")
          if s then c.freed["s" .. s] = {walk = tonumber(walk) / 1000, jump = tonumber(jump) / 1000} end
        end
      end
    end
    facts["sandtide.curse"] = c
  end
  local function curse(text)
    local c = curses()
    for _, s in ipairs(numbers(split(text, "|")[1])) do
      -- the latest curse is sent again at every turn start, so it may name a worm that has broken out since
      if not c.freed["s" .. s] then c.cursed["s" .. s] = true end
    end
  end
  local function breakout(text)
    local f = split(text, ",")
    if f[1] ~= "t" or not int(f[3]) then return end
    local s, c = "s" .. int(f[3]), curses()
    c.cursed[s] = nil
    c.freed[s] = c.freed[s] or {}
  end

  ADAPT.list = {
    kindjal = {
      version = "1.5.0",
      weapons = {
        kWeaponGraveSpade = {roles = {"melee", "dig", "execute"}, fire = "tap",
          strike = {when = "worm-in-reach", reach = 20},
          dig = {reachMin = 36, reachMax = 84, radius = 22, strokeTicks = 18, endsTurn = false},
          once = {per = "team", effect = "kill", note = "kindjal.execUsed"}, value = {kill = 1, dig = 0.1}},
        kWeaponAcidFlask = {roles = {"attack", "area", "poison"}, extraBursts = {{40, 0, 0}, {-40, 0, 0}}, poison = true,
          fuse = "impact"},
        kWeaponAcidSpitter = {roles = {"attack", "poison"}, poison = true},
        kWeaponCrucible = {roles = {"attack", "area"}},
      },
      messages = {["Kindjal.Spade"] = spade},
    },
    sandtide = {
      version = "1.1.1",
      weapons = {},
      messages = {["Sandtide.Line"] = line, ["Sandtide.Clock"] = clock, ["Sandtide.State"] = state,
        ["Sandtide.Curse"] = curse, ["Sandtide.Break"] = breakout},
    },
  }

  local function major(v) return tostring(v):match("^(%d+)") end

  -- The adapter for a mod's version, or nil.
  function ADAPT.get(mod, version)
    local a = ADAPT.list[mod]
    if a and major(a.version) == major(version) then return a end
  end

  -- A fact by its note name, or nil.
  function ADAPT.fact(name) return facts[name] end

  function ADAPT.reset()
    facts, chopped = {}, false
  end

  -- The messages are read whatever the version says; a text of another form leaves the facts alone.
  for _, a in pairs(ADAPT.list) do
    for name, fn in pairs(a.messages) do
      U.on(name, function(p) if type(p) == "table" and type(p.value) == "string" then fn(p.value) end end)
    end
  end
  U.on("melange.match.start", ADAPT.reset)
  U.on("melange.match.end", ADAPT.reset)
end
