-- A fake `wum.rules` for Landsraad's offline tests (the answers of the Melange 0.18 API, with a small registry).
--
--   require("mock_rules").install(mock, wum)     (mock_wum.new does it)
--
-- Knobs on mock.rules:
--   draft, rev                the core draft and its revision
--   lobbyTable                the table wum.rules.lobby() returns (mock.rules.lobby(owner, doc, members) builds one)
--   matchDoc                  what wum.rules.match() returns (a resolved document)
--   active                    the "use these rules" switch
--   writes                    how many setDraft calls were accepted
--   external(doc, source)     a change behind the plugin's back: bumps rev and emits melange.rules
--   presets                   slug -> {name, doc}
--   maxSlots                  the worm ceiling the registry reports (32 = Melange 0.20; 16 = a 0.19 core, whose registry
--                             has no maxSlots and whose teams member refuses `slots`); default 32
--   v21                       true: the AI-team layer of Melange 0.21 (teams.ai, sides, max, takeover; registry().ai);
--                             default off, as on 0.19 and 0.20
--   maxTeams                  with v21: what the registry reports (4 or 8, default 8)
--   noBrain                   with v21: no brain mod is enabled (registry().ai is empty, a roster is ai_unavailable)
-- The registry: vanilla Standard and Pro, kanly (declared, locks Wins), sandtide/sandworms (declared, mod sandtide,
-- locks SuddenDeath, one preset).
local M = {}

local function copy(v)
  if type(v) ~= "table" then return v end
  local t = {}
  for k, x in pairs(v) do t[k] = copy(x) end
  return t
end

local DEFAULTS = {
  ["vanilla/FE.Scheme.Standard"] = {scheme = {TurnTime = 45000, WormHealth = 100, RoundTime = 300000, SuddenDeath = 0, Wins = 2}},
  ["vanilla/FE.Scheme.Pro"] = {scheme = {TurnTime = 20000, WormHealth = 100, RoundTime = 300000, SuddenDeath = 0, Wins = 2}},
  ["kanly/kanly"] = {scheme = {TurnTime = 45000, WormHealth = 100, RoundTime = 300000, SuddenDeath = 0, Wins = 1}, lock = {Wins = 1}},
  ["sandtide/sandworms"] = {scheme = {TurnTime = 30000, WormHealth = 100, RoundTime = 300000, SuddenDeath = 1, Wins = 2},
    lock = {SuddenDeath = 1}, mods = {sandtide = {teamClockMs = 180000}}},
}

local FIELDS = {
  TurnTime = {type = "int", min = 5000, max = 300000, step = 1000, unit = "ms", group = "time", label = "Turn time",
    help = "Time a worm has to act."},
  WormHealth = {type = "int", min = 1, max = 1000, step = 1, unit = "hp", group = "worms", label = "Worm health",
    help = "Starting health of every worm."},
  RoundTime = {type = "int", min = 60000, max = 3600000, step = 1000, unit = "ms", group = "time", label = "Round time",
    help = "When it runs out, sudden death starts."},
  SuddenDeath = {type = "enum", min = 0, max = 2, step = 1, group = "suddendeath", label = "Sudden death",
    help = "What happens when the round time runs out.",
    options = {{value = 0, label = "1 health"}, {value = 1, label = "Raise water"}, {value = 2, label = "Draw round"}}},
  Wins = {type = "int", min = 1, max = 9, step = 1, group = "match", label = "Rounds to win", earlyRead = true,
    help = "Rounds a team must win."},
  Objects = {type = "enum", min = 0, max = 3, step = 1, group = "objects", label = "Mines and oil drums",
    help = "Land objects.",
    options = {{value = 0, label = "None"}, {value = 1, label = "Mines"}, {value = 2, label = "Oil drums"}, {value = 3, label = "Full"}}},
  MineFactoryOn = {type = "bool", min = 0, max = 1, step = 1, group = "objects", label = "Mine factory", help = "Mines appear over time."},
  AssistedShotLevel = {type = "strenum", min = 0, max = 2, step = 1, group = "match", label = "Assisted shot",
    options = {{value = 0, key = "AssistedShot.Beginner", label = "Beginner"}, {value = 1, key = "AssistedShot.Intermediate", label = "Standard"},
      {value = 2, key = "AssistedShot.Pro", label = "Pro"}}},
  HealthInCrates = {type = "int", min = 0, max = 500, step = 1, unit = "hp", group = "crates", label = "Health per crate"},
  RandomCrateChancePerTurn = {type = "int", min = 0, max = 100, step = 1, unit = "%", group = "crates", label = "Crate chance per turn"},
  MineFuse = {type = "int", min = -1, max = 10, step = 1, unit = "s", group = "objects", label = "Mine fuse"},
  LandTime = {type = "int", min = 0, max = 20000, step = 1000, unit = "ms", group = "time", label = "Land time"},
  RopeTime = {type = "int", min = 0, max = 20000, step = 1000, unit = "ms", group = "time", label = "Rope time"},
  HotSeat = {type = "int", min = 0, max = 30000, step = 1000, unit = "ms", group = "time", label = "Hot seat time"},
  Special = {type = "int", min = 0, max = 0, step = 1, group = "special", label = "Special"},
}
local FIELD_ORDER = {"AssistedShotLevel", "Wins", "WormHealth", "RoundTime", "TurnTime", "Objects", "RandomCrateChancePerTurn",
  "HealthInCrates", "SuddenDeath", "MineFuse", "MineFactoryOn", "LandTime", "RopeTime", "HotSeat", "Special"}
-- values every mode has beyond DEFAULTS
local BASE = {Objects = 3, MineFactoryOn = false, AssistedShotLevel = "AssistedShot.Intermediate", HealthInCrates = 25,
  RandomCrateChancePerTurn = 30, MineFuse = 3, Special = 0, LandTime = 3000, RopeTime = 5000, HotSeat = 5000}

M.WEAPONS = {
  {key = "Bazooka", id = 1, kind = "weapon", cell = 0, name = "Ripper", vanillaName = "Bazooka", tags = {"explosive", "ballistic"},
    help = "Fires a rocket.", base = {ammo = 5, crate = 8, delay = 0},
    clones = {{name = "kWeaponAcidSpitter", title = "Acid Spitter", cell = 4}}},
  {key = "Grenade", id = 2, kind = "weapon", cell = 1, name = "Grenade", vanillaName = "Grenade", tags = {"explosive", "thrown"},
    help = "Throw it.", base = {ammo = -1, crate = 8, delay = 0}},
  {key = "HolyHandGrenade", id = 3, kind = "weapon", cell = 2, name = "Holy Hand Grenade", vanillaName = "Holy Hand Grenade",
    tags = {"explosive", "thrown"}, help = "Hallelujah.", base = {ammo = 1, crate = 2, delay = 1}},
  {key = "Sheep", id = 4, kind = "weapon", cell = 3, name = "Sheep", vanillaName = "Sheep", tags = {"explosive", "animal"},
    help = "A sheep.", base = {ammo = 1, crate = 3, delay = 0}},
  {key = "Airstrike", id = 5, kind = "weapon", cell = 6, name = "Air Strike", vanillaName = "Air Strike", tags = {"airstrike", "explosive"},
    help = "Call in bombers.", base = {ammo = 1, crate = 5, delay = 2}},
  {key = "BaseballBat", id = 6, kind = "weapon", cell = 7, name = "Baseball Bat", vanillaName = "Baseball Bat", tags = {"melee"},
    help = "Home run.", base = {ammo = -1, crate = 6, delay = 0}},
  {key = "Girder", id = 7, kind = "utility", cell = 12, name = "Girder", vanillaName = "Girder", tags = {"utility"},
    help = "Build a bridge.", base = {ammo = 3, crate = 4, delay = 0}},
  {key = "Teleport", id = 8, kind = "utility", cell = 41, name = "Teleport", vanillaName = "Teleport", tags = {"utility", "movement"},
    help = "Go.", base = {ammo = 1, crate = 4, delay = 0}, takenBy = "Grave Spade"},
  {key = "DoubleDamage", id = 9, kind = "utility", name = "Double Damage", vanillaName = "Double Damage", tags = {"utility"},
    help = "Crate only.", base = {ammo = 0, crate = 5, delay = 0}},
  {key = "HealthMystery", id = 10, kind = "mystery", name = "Health", vanillaName = "Health", tags = {"utility"},
    help = "A health crate.", base = {ammo = 0, crate = 40, delay = 0}},
  {key = "WeaponMystery", id = 11, kind = "mystery", name = "Weapon", vanillaName = "Weapon", tags = {"utility"},
    help = "A weapon crate.", base = {ammo = 0, crate = 30, delay = 0}},
}

function M.dump(v)
  if type(v) ~= "table" then return tostring(v) end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = tostring(k) end
  table.sort(keys)
  local out = {}
  for _, k in ipairs(keys) do
    local x = v[k]
    if x == nil then x = v[tonumber(k)] end
    out[#out + 1] = k .. "=" .. M.dump(x)
  end
  return "{" .. table.concat(out, ",") .. "}"
end

function M.install(mock, wum)
  local r = {rev = 0, writes = 0, active = false, presets = {}, lobbyTable = {inLobby = false}}
  mock.rules = r
  local api = {}
  wum.rules = api

  local modes = {
    {id = "vanilla/FE.Scheme.Standard", title = "Standard", blurb = "The standard game style.", kind = "vanilla"},
    {id = "vanilla/FE.Scheme.Pro", title = "Pro", blurb = "Short turns.", kind = "vanilla"},
    {id = "kanly/kanly", title = "Kanly", kind = "declared", mod = "kanly", lock = {Wins = 1}, hasCard = true,
      featured = {{field = "TurnTime", label = "Turn clock"}},
      blurb = "Five minutes, then water. A long blurb that goes past two lines of the card on purpose."},
    {id = "sandtide/sandworms", title = "Sandworms", blurb = "The sand curse.", kind = "declared", mod = "sandtide",
      lock = {SuddenDeath = 1}, featured = {{field = "SuddenDeath"}, {field = "WormHealth"}}, settings = {{key = "teamClockMs", type = "int", unit = "ms", step = 15000, min = 30000, max = 600000, default = 180000,
        label = "Team clock", help = "How long each team's sand lasts."}},
      presets = {{id = "quick", label = "Quick sands", values = {teamClockMs = 90000}}}},
  }
  local fields = {}
  for _, k in ipairs(FIELD_ORDER) do
    local f = copy(FIELDS[k])
    f.name = k
    f.editable = true
    fields[#fields + 1] = f
  end
  local registry = {modes = modes, fields = fields, mods = {
    {id = "sandtide", name = "Sandtide", version = "1.1.0", enabled = true,
      match = {{key = "teamClockMs", type = "int", unit = "ms", step = 15000, min = 30000, max = 600000, default = 180000, label = "Team clock",
          help = "How long each team's sand lasts."},
        {key = "showClock", type = "bool", default = true, label = "Show the clock"},
        {key = "clockSize", type = "int", min = 1, max = 5, default = 3, label = "Clock size", when = {showClock = true}},
        {key = "curseStyle", type = "enum", options = {"slow", "fast"}, labels = {"Slow curse", "Fast curse"}, default = "slow",
          label = "Curse style"}},
      player = {{key = "volume", type = "int", min = 0, max = 100, default = "60"},
        {key = "fx", type = "enum", options = {"subtle", "full", "dramatic"}, default = "dramatic"}}},
    {id = "bloodsand", name = "Bloodsand", version = "1.6.0", enabled = true, match = {},
      player = {{key = "amount", type = "enum", options = {"off", "light", "heavy", "absurd"}, default = "heavy"},
        {key = "skin", type = "bool", default = "true"}}},
    {id = "idle", name = "Idle mod", version = "1.0.0", enabled = false, match = {}, player = {{key = "x", type = "bool", default = "true"}}},
  }}

  -- the four counts of a teams member (0 = the lobby's own)
  local function teamWorms(t)
    local out = {0, 0, 0, 0}
    if type(t) == "table" then
      if type(t.worms) == "number" then
        for i = 1, 4 do out[i] = t.worms end
      elseif type(t.worms) == "table" then
        for i = 1, 4 do out[i] = t.worms[i] or 0 end
      end
    end
    return out
  end

  registry.teams = {maxPerTeam = 8, maxTotal = 16, maxTeams = 4, spawns = {"safe", "engine"}}
  -- a 0.19 core's teams member has no slots (the registry has neither maxSlots nor slots)
  local function teamsRegistry()
    local t = copy(registry.teams)
    if (r.maxSlots or 32) >= 32 then t.maxSlots, t.slots = 32, {16, 32} end
    if r.v21 then t.maxTeams, t.aiReady = r.maxTeams or 8, true end
    return t
  end

  -- a brain mod's catalogue, shaped as registry().ai has it
  local CATALOG = {mod = "mentat", version = "1.0.0", levels = {}, personas = {
    {id = "sardaukar", label = "Sardaukar", teamNames = {"Iron Legion", "Grey Cohort"}},
    {id = "tactician", label = "Tactician", teamNames = {"Cold Calculus", "Quiet Ledger"}},
    {id = "smuggler", label = "Smuggler", teamNames = {"Night Cargo", "Dune Runners"}},
    {id = "companion", label = "Phone", teamNames = {}},
    {id = "random", label = "Random", teamNames = {}},
    {id = "neutral", label = "Neutral", teamNames = {"Nobody"}, hidden = true}}}
  for i = 1, 6 do CATALOG.levels[i] = {level = i, label = i == 6 and "God" or ("CPU " .. i), god = i == 6} end
  M.CATALOG = CATALOG

  -- ParseAi, ParseSides and the counts of the core's doc.cpp (0.21), the codes and paths Landsraad meets
  local function parseRoster(t, out, add)
    local ok = true
    local function bad(...) add(...); ok = false end
    local ai, sides = t.ai or {}, t.sides or {}
    if t.max ~= nil and t.max ~= 4 and t.max ~= 8 then bad("teams.max", "enum", "teams.max must be one of 4, 8") end
    local max = t.max == 8 and 8 or 4
    if #sides > 4 then bad("teams.sides", "too_many_sides", "at most 4 sides") end
    local seen, kind, humans = {}, nil, 0
    for i, l in ipairs(sides) do
      local p = "teams.sides[" .. (i - 1) .. "]"
      if #l < 1 or #l > 4 then bad(p, "range", "1 to 4 keys") end
      for j, k in ipairs(l) do
        local kt = type(k)
        if kt ~= "string" and not (kt == "number" and k >= 1 and k <= 4) or (kind and kind ~= kt) then bad(p .. "[" .. (j - 1) .. "]", "type", "bad key") end
        kind = kind or kt
        if seen[k] then bad(p .. "[" .. (j - 1) .. "]", "duplicate_key", "listed twice") end
        seen[k] = true
        humans = humans + 1
      end
    end
    if #ai > 0 and r.noBrain then bad("teams.ai", "ai_unavailable", "no brain mod") end
    local FIELD = {name = 1, owner = 1, level = 1, persona = 1, seed = 1, worms = 1, side = 1, brain = 1, seat = 1}
    for i, a in ipairs(ai) do
      local p = "teams.ai[" .. (i - 1) .. "]"
      local function int(k, lo, hi, need)
        local v = a[k]
        if v == nil and not need then return end
        if math.type(v) ~= "integer" then bad(p .. "." .. k, v == nil and "missing" or "type", "must be a whole number")
        elseif v < lo or v > hi then bad(p .. "." .. k, "range", "out of range", {min = lo, max = hi}) end
      end
      for k in pairs(a) do if not FIELD[k] then bad(p .. "." .. tostring(k), "unknown_field", "not an AI team field") end end
      if type(a.name) ~= "string" or #a.name < 1 or #a.name > 31 then bad(p .. ".name", "range", "1 to 31 bytes") end
      int("level", 1, 6, true); int("seed", 0, 16777215, true); int("worms", 1, 8, true); int("side", 1, 4)
      local known = false
      for _, c in ipairs(CATALOG.personas) do known = known or (c.id == a.persona and c.id ~= "random") end
      if not known then bad(p .. ".persona", "enum", "not a persona") end
    end
    if type(t.takeover) == "table" and t.takeover.on and r.noBrain then bad("teams.takeover", "ai_unavailable", "no brain mod") end
    -- a seat plays its owner's own team: it adds none
    local added = {}
    for _, a in ipairs(ai) do if not a.seat then added[#added + 1] = a end end
    local teams = #added + math.max(1, humans)
    if #added > 0 and teams > max then bad("teams.ai", "too_many_teams", teams .. " teams; the match holds " .. max) end
    if teams > 4 then
      local used, n, own = {}, #sides, #sides == 0 and 1 or 0
      for i = 1, #sides do used[i] = true end
      for _, a in ipairs(added) do
        if not a.side then own = own + 1 elseif not used[a.side] then used[a.side] = true; n = n + 1 end
      end
      if n + own > 4 then bad("teams.sides", "too_many_sides", (n + own) .. " sides") end
    end
    out.ai, out.sides, out.max, out.takeover = ai, sides, max, t.takeover
    return ok
  end

  -- ParseTeams of the core (src/rules/doc.cpp), problems 0-based in the entry paths ("teams.worms[1]" is the 2nd entry).
  -- A Lua table cannot tell [] from {}: an empty one is read as the empty array, one with other keys as an object.
  local function isInt(v) return type(v) == "number" and v == math.floor(v) and v == v end
  local function parseTeams(t, problems)
    local function add(path, code, message, extra)
      local p = {path = path, code = code, message = message}
      for k, v in pairs(extra or {}) do p[k] = v end
      problems[#problems + 1] = p
    end
    if type(t) ~= "table" then add("teams", "type", "teams must be an object (worms, spawns, slots)"); return nil end
    for k in pairs(t) do
      if type(k) == "number" then add("teams", "type", "teams must be an object (worms, spawns, slots)"); return nil end
    end
    local out, ok = {worms = {0, 0, 0, 0}, spawns = "safe", anyWorms = false, slots = 16}, true
    local w32 = (r.maxSlots or 32) >= 32
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
      local v, path = t[k], "teams." .. k
      if k == "worms" then
        if isInt(v) then
          if v < 1 or v > 8 then add(path, "range", path .. " must be 1 to 8", {min = 1, max = 8}); ok = false
          else for i = 1, 4 do out.worms[i] = v end; out.anyWorms = true end
        elseif type(v) == "table" then
          if #v < 1 or #v > 4 then
            add(path, "range", path .. " must have 1 to 4 entries", {min = 1, max = 4}); ok = false
          else
            for i = 1, #v do
              local e, ep = v[i], path .. "[" .. (i - 1) .. "]"
              if not isInt(e) then add(ep, "type", ep .. " must be a whole number, 0 to 8"); ok = false
              elseif e < 0 or e > 8 then add(ep, "range", ep .. " must be 0 to 8", {min = 0, max = 8}); ok = false
              else out.worms[i] = e end
            end
            out.anyWorms = out.worms[1] + out.worms[2] + out.worms[3] + out.worms[4] > 0
          end
        else
          add(path, "type", path .. " must be a number 1 to 8 or an array of up to 4 numbers"); ok = false
        end
      elseif k == "spawns" then
        if v ~= "safe" and v ~= "engine" then
          add(path, "enum", path .. " must be one of safe, engine", {allowed = {"safe", "engine"}}); ok = false
        else out.spawns = v end
      elseif k == "slots" and w32 then
        if v ~= 16 and v ~= 32 then
          add(path, "enum", path .. " must be one of 16, 32", {allowed = {"16", "32"}}); ok = false
        else out.slots = v end
      elseif r.v21 and (k == "ai" or k == "sides" or k == "max" or k == "takeover") then
        if k ~= "max" and type(v) ~= "table" then add(path, "type", "bad"); ok = false end
      else
        add(path, "unknown_field", "'" .. k .. "' is not a teams field (" .. (w32 and "worms, spawns, slots" or "worms, spawns") .. ")"); ok = false
      end
    end
    if ok and r.v21 then ok = parseRoster(t, out, add) end
    return ok and out or nil
  end

  -- the core's teams::Plan (src/rules/teams_plan.cpp): counts (0 = the lobby's, else 1, held to 1..8), the cap of 16
  -- (the largest team drops, ties to the highest team, never below 1)
  local function plan(w, lobby, n, slots, ai)
    local counts, requested, total, clamped = {}, {}, 0, false
    local cap = slots == 32 and 32 or 16
    local humans = n
    if ai then
      local all = ai
      ai = {}
      for _, a in ipairs(all) do if not a.seat then ai[#ai + 1] = a end end
      w = copy(w)
      for i, a in ipairs(ai) do w[n + i] = a.worms end
      n = n + #ai
    end
    for i = 1, n do
      local c = (w[i] or 0) > 0 and w[i] or ((lobby and isInt(lobby[i])) and lobby[i] or 0)
      c = c < 1 and 1 or c > 8 and 8 or c
      requested[i], counts[i], total = c, c, total + c
    end
    while total > cap do
      local big = 1
      for i = 2, n do if counts[i] >= counts[big] then big = i end end
      if counts[big] <= 1 then break end
      counts[big] = counts[big] - 1
      total = total - 1
      clamped = true
    end
    return {counts = counts, requested = requested, clamped = clamped, total = total, cap = (r.maxSlots or 32) >= 32 and cap or nil,
      humans = ai and humans or nil, ai = ai and #ai or nil}
  end

  -- teamPlan(docOrTeams, nTeams[, lobbyCounts]) -> plan | nil, "invalid", problems (the core's RulesTeamPlan)
  function api.teamPlan(a, n, lobby)
    if type(n) ~= "number" or n ~= math.floor(n) then error("bad argument #2 (number has no integer representation)") end
    local top = r.v21 and 8 or 4
    if n < 1 or n > top then error("nTeams must be 1 to " .. top) end
    local t = a
    if type(a) == "table" and (a.teams ~= nil) then t = a.teams
    elseif type(a) == "table" and (a.mode ~= nil or a.format ~= nil) then t = {} end
    local problems = {}
    local spec = parseTeams(t, problems)
    if not spec then return nil, "invalid", problems end
    if r.v21 and n + #spec.ai > math.max(spec.max, #spec.ai == 0 and n or 0) then
      return nil, "invalid", {{path = "teams.ai", code = "too_many_teams", message = "too many teams"}}
    end
    return plan(spec.worms, lobby, n, spec.slots, r.v21 and spec.ai or nil)
  end

  -- Kanly's second mode and a Sandworms preset that changes nothing, as the real mods have them (mock.rules.addMelee())
  function r.addMelee()
    DEFAULTS["kanly/kanly-melee"] = {scheme = {TurnTime = 45000, WormHealth = 100, RoundTime = 300000, SuddenDeath = 0, Wins = 1}, lock = {Wins = 1}}
    table.insert(modes, 4, {id = "kanly/kanly-melee", title = "Kanly Melee", kind = "declared", mod = "kanly", lock = {Wins = 1}, hasCard = true,
      featured = {{field = "TurnTime", label = "Turn time"}}, blurb = "Bats and punches."})
    table.insert(modes[5].presets, 1, {id = "chess", label = "Chess", values = {teamClockMs = 180000}})
  end

  -- wum.rules.start and its two companions (Melange 0.21): mock.rules.startApi(). mock.rules.started lists the calls with the
  -- draft they used; mock.rules.startCan and startError are what startStatus says.
  function r.startApi()
    r.started, r.startCan, r.startSeq = {}, "", 0
    function api.start(o)
      if r.startCan ~= "" then return false, r.startCan, "refused" end
      r.startSeq = r.startSeq + 1
      r.started[#r.started + 1] = {humans = o.humans, map = o.map, doc = copy(r.draft), active = r.active}
      r.startPending, r.startError = true, ""
      return true
    end
    function api.startStatus()
      return {can = r.startCan, pending = r.startPending == true, error = r.startError or "", detail = "", seq = r.startSeq}
    end
    function api.maps()
      return {{id = "Multi/Two", title = "Two Towers", mod = false}, {id = "Multi/Bay", title = "Quiet Bay", mod = false}, {id = "dunes", title = "Dunes", mod = true}}
    end
  end

  function api.registry()
    local out = copy(registry)
    out.teams = teamsRegistry()
    if r.v21 then out.ai = r.noBrain and {} or {copy(CATALOG)} end
    return out
  end
  function api.frontendScheme() return mock.rules.frontend or "FE.Scheme.Standard" end

  local function modeOf(id)
    for _, m in ipairs(modes) do if m.id == id then return m end end
  end

  -- the flat resolved values of a document
  local function flat(doc)
    local d = DEFAULTS[doc.mode]
    local out = {}
    for k, v in pairs(BASE) do out["scheme." .. k] = v end
    for k, v in pairs(d.scheme) do out["scheme." .. k] = v end
    for mod, t in pairs(d.mods or {}) do
      for k, v in pairs(t) do out["mods." .. mod .. "." .. k] = v end
    end
    for k, v in pairs(doc.scheme or {}) do out["scheme." .. k] = v end
    for w, t in pairs(doc.weapons or {}) do
      for f, v in pairs(t) do out["weapons." .. w .. "." .. f] = v end
    end
    for mod, t in pairs(doc.mods or {}) do
      for k, v in pairs(t) do out["mods." .. mod .. "." .. k] = v end
    end
    local w = teamWorms(doc.teams)
    for i = 1, 4 do
      if w[i] ~= 0 then out["teams.worms." .. i] = w[i] end
    end
    if type(doc.teams) == "table" and doc.teams.slots == 32 then out["teams.slots"] = 32 end
    local tm = r.v21 and type(doc.teams) == "table" and doc.teams or {}
    if tm.max == 8 then out["teams.max"] = 8 end
    for i, a in ipairs(tm.ai or {}) do
      for k, v in pairs(a) do out["teams.ai." .. i .. "." .. k] = v end
    end
    for i, l in ipairs(tm.sides or {}) do out["teams.sides." .. i] = table.concat(l, ",") end
    for k, v in pairs(tm.takeover or {}) do out["teams.takeover." .. k] = v end
    out["teams.spawns"] = type(doc.teams) == "table" and (doc.teams.spawns or "safe") or "engine"
    return out
  end

  local function change(path, from, to)
    local kind, a, b = path:match("^(%a+)%.([^%.]+)%.?(.*)$")
    local c = {path = path, from = from, to = to}
    if kind == "scheme" then c.kind, c.key = "scheme", a
    elseif kind == "weapons" then c.kind, c.key, c.field = "weapon", a, b
    elseif kind == "teams" then c.kind, c.key = "teams", (b ~= "" and (a .. "." .. b) or a)
    else c.kind, c.mod, c.key = "setting", a, b end
    return c
  end

  -- diff(a[, b]): from b... no: from a to b; without b, from a's mode defaults to a.
  function api.diff(a, b)
    local from, to
    if b then from, to = flat(a), flat(b) else from, to = flat({mode = a.mode}), flat(a) end
    local keys, seen = {}, {}
    for _, t in ipairs{from, to} do
      for p in pairs(t) do
        if not seen[p] then seen[p] = true; keys[#keys + 1] = p end
      end
    end
    local function order(p) return p == "teams.spawns" and "teams.worms.9" or p end
    table.sort(keys, function(x, y) return order(x) < order(y) end)
    local list = {}
    if b and a.mode ~= b.mode then
      list[#list + 1] = {kind = "mode", path = "mode", key = "mode", from = a.mode, to = b.mode}
    end
    for _, p in ipairs(keys) do
      if from[p] ~= to[p] then list[#list + 1] = change(p, from[p], to[p]) end
    end
    return list, #list
  end

  function api.validate(doc)
    if type(doc) == "string" then
      local ok, d = pcall(require("mock_wum").jsonDecode, doc)
      if not ok or type(d) ~= "table" then
        return false, {{path = "format", code = "not_json", message = "not valid JSON"}}
      end
      if d.format ~= "melange-rules-1" then
        return false, {{path = "format", code = "bad_format", message = "expected melange-rules-1"}}
      end
      doc = d
    end
    local problems = {}
    local m = type(doc) == "table" and modeOf(doc.mode)
    if not m then return false, {{path = "mode", code = "unknown_mode", message = "unknown mode"}} end
    local lock = DEFAULTS[doc.mode].lock or {}
    for k, v in pairs(doc.scheme or {}) do
      local f = FIELDS[k]
      if not f then problems[#problems + 1] = {path = "scheme." .. k, code = "unknown_field", message = "unknown field"}
      elseif lock[k] then problems[#problems + 1] = {path = "scheme." .. k, code = "locked", message = "locked by the mode"}
      elseif f.type == "bool" then
        if type(v) ~= "boolean" then problems[#problems + 1] = {path = "scheme." .. k, code = "type", message = "must be true or false"} end
      elseif f.type == "strenum" then
        if type(v) ~= "string" then problems[#problems + 1] = {path = "scheme." .. k, code = "type", message = "must be a string"} end
      elseif type(v) ~= "number" or v < f.min or v > f.max then
        problems[#problems + 1] = {path = "scheme." .. k, code = "range", message = "out of range"}
      end
    end
    if doc.teams ~= nil then
      local tp = {}
      parseTeams(doc.teams, tp)
      for _, p in ipairs(tp) do problems[#problems + 1] = p end
    end
    local LIM = {ammo = {-1, 99}, delay = {0, 20}, crate = {0, 100}}
    for k, t in pairs(doc.weapons or {}) do
      for f, v in pairs(t) do
        local l = LIM[f]
        if not l then problems[#problems + 1] = {path = "weapons." .. k .. "." .. f, code = "unknown_field", message = "unknown"}
        elseif type(v) ~= "number" or v < l[1] or v > l[2] then
          problems[#problems + 1] = {path = "weapons." .. k .. "." .. f, code = "range", message = "out of range"}
        end
      end
    end
    for mod, t in pairs(doc.mods or {}) do
      if mod ~= "sandtide" and mod ~= "kanly" then
        for k in pairs(t) do
          problems[#problems + 1] = {path = "mods." .. mod .. "." .. k, code = "unknown_mod", message = "unknown mod"}
        end
      end
    end
    if #problems > 0 then return false, problems end
    return true, {}
  end

  -- the resolved document: every scheme value
  function api.resolve(doc)
    local ok, problems = api.validate(doc)
    if not ok then return nil, "invalid", problems end
    local out = {format = "melange-rules-1", resolved = 1, mode = doc.mode, scheme = {}}
    for path, v in pairs(flat(doc)) do
      local k = path:match("^scheme%.(.+)$")
      if k then out.scheme[k] = v end
    end
    -- the teams member of the resolved form: {spawns, worms = 4-array (left out when no entry is set)}; absent when it
    -- changes nothing (engine spawns and no counts)
    if doc.teams ~= nil then
      local spec = parseTeams(doc.teams, {})
      local roster = r.v21 and spec and (#spec.ai > 0 or #spec.sides > 0 or spec.max == 8 or (spec.takeover and spec.takeover.on))
      if spec and (roster or not (spec.spawns == "engine" and not spec.anyWorms)) then
        out.teams = {spawns = spec.spawns}
        if roster then
          out.teams.ai = #spec.ai > 0 and copy(spec.ai) or nil
          out.teams.sides = #spec.sides > 0 and copy(spec.sides) or nil
          out.teams.max = spec.max == 8 and 8 or nil
          out.teams.takeover = spec.takeover and spec.takeover.on and copy(spec.takeover) or nil
        end
        if spec.slots == 32 then out.teams.slots = 32 end
        if spec.anyWorms then out.teams.worms = {spec.worms[1], spec.worms[2], spec.worms[3], spec.worms[4]} end
      end
    end
    return out, "0123456789abcdef"
  end

  function api.draft()
    if not r.draft then return nil, r.rev end
    return copy(r.draft), r.rev
  end

  function api.setDraft(doc, opts)
    if r.lobbyTable.inLobby and not r.lobbyTable.owner then return false, "not-host" end
    if opts and opts.baseRev and opts.baseRev ~= r.rev then return false, "conflict", {rev = r.rev} end
    local ok, problems = api.validate(doc)
    if not ok then return false, "invalid", problems end
    r.draft, r.rev = copy(doc), r.rev + 1
    r.writes = r.writes + 1
    return true, r.rev, "0123456789abcdef"
  end

  function api.active(on)
    if on ~= nil then r.active = on and true or false end
    return r.active
  end
  function api.isActive() return r.active end
  function api.lobby() return copy(r.lobbyTable) end
  function api.match()
    if not r.matchDoc then return nil end
    return copy(r.matchDoc), "0123456789abcdef", r.matchSource or "draft"
  end
  -- A small panel: Bazooka at cell 0, a clone-only cell, the HHG, Sheep, a renamed weapon, utilities, crate-only items
  -- and mysteries. mock.rules.weaponRows replaces it; weapons(modeId) answers with the mode's base values.
  local function baseFor(modeId, row)
    local b = copy(row.base)
    if modeId == "kanly/kanly" and row.key == "Sheep" then b.ammo = 0 end
    return b
  end
  function api.weapons(modeId)
    if modeId ~= nil and not DEFAULTS[modeId] and not modeOf(modeId) then error("unknown mode") end
    local out = {}
    for _, r in ipairs(r.weaponRows or M.WEAPONS) do
      local w = copy(r)
      w.base = baseFor(modeId, r)
      out[#out + 1] = w
    end
    return out
  end
  -- a texture id for a mode with a card (what the core hands the calling mod); nil, reason otherwise
  r.cardTextures = {}
  function api.cardTexture(id)
    for _, m in ipairs(modes) do
      if m.id == id and m.hasCard then
        if not r.cardTextures[id] then
          r.nextTexture = (r.nextTexture or 900) + 1
          r.cardTextures[id] = r.nextTexture
        end
        return r.cardTextures[id]
      end
    end
    return nil, "no-card"
  end

  -- the scene follows the turn (a match when a turn exists); mock.scene forces one ("menu" with a demo behind it)
  function wum.game.scene()
    if mock.scene then return mock.scene end
    return wum.game.turn() and "match" or "menu"
  end

  api.presets = {}
  r.presetsLog = {}
  local function slugOf(name)
    local sl = tostring(name):lower():gsub("[^%w]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
    return sl:sub(1, 48)
  end
  function api.presets.dir() return r.presetDir or "C:/Docs/Melange/rules/presets" end
  function api.presets.list()
    local out = {}
    for slug, p in pairs(r.presets) do
      local ok, problems = api.validate(p.doc)
      local e = {slug = slug, name = p.name, mode = p.doc.mode, valid = ok, modified = p.modified or 1700000000}
      if ok then e.changes = select(2, api.diff(p.doc)) else e.errors = problems end
      out[#out + 1] = e
    end
    table.sort(out, function(a, b) return a.slug < b.slug end)
    return out
  end
  function api.presets.load(slug)
    local p = r.presets[slug]
    if not p then return nil, "not-found" end
    local ok, problems = api.validate(p.doc)
    if not ok then return nil, "invalid", problems end
    return copy(p.doc), p.name
  end
  function api.presets.save(name, doc, overwrite)
    local text
    if type(doc) == "string" then
      local ok, problems = api.validate(doc)
      if not ok then return false, "invalid", problems end
      doc = require("mock_wum").jsonDecode(doc)
    else
      local ok, problems = api.validate(doc)
      if not ok then return false, "invalid", problems end
    end
    local slug = slugOf(name)
    if slug == "" or #tostring(name) > 80 then return false, "bad-name" end
    if r.presets[slug] and not overwrite then return false, "exists" end
    doc = copy(doc)
    doc.name = name
    r.presets[slug] = {name = name, doc = doc, modified = 1700000000 + (r.writes or 0)}
    r.presetsLog[#r.presetsLog + 1] = "save " .. slug
    return true, slug
  end
  function api.presets.delete(slug)
    if not r.presets[slug] then return false, "not-found" end
    r.presets[slug] = nil
    r.presetsLog[#r.presetsLog + 1] = "delete " .. slug
    return true
  end
  function api.presets.rename(slug, newName)
    local p = r.presets[slug]
    if not p then return false, "not-found" end
    local ns = slugOf(newName)
    if ns == "" then return false, "bad-name" end
    if ns ~= slug and r.presets[ns] then return false, "exists" end
    r.presets[slug] = nil
    p.name = newName
    p.doc.name = newName
    r.presets[ns] = p
    r.presetsLog[#r.presetsLog + 1] = "rename " .. slug .. " " .. ns
    return true, ns
  end

  -- a change behind the plugin's back (the MCP, the AI route)
  function r.external(doc, source)
    r.draft, r.rev = copy(doc), r.rev + 1
    mock.emit("melange.rules", {type = "external", source = source})
  end

  -- a lobby as wum.rules.lobby() reports it; the hash follows the document so a change moves it
  function r.lobby(owner, doc, members)
    local _, n = api.diff(doc)
    local dumped, sum = M.dump(doc), 0
    for i = 1, #dumped do sum = (sum * 31 + dumped:byte(i)) % 1000000007 end
    local h = string.format("%016x", sum * 7919 + n)
    r.lobbyTable = {inLobby = true, owner = owner, hash16 = h, mode = doc.mode, modeTitle = (modeOf(doc.mode) or {}).title,
      changes = n, doc = copy(doc), members = copy(members or {}), holding = false, status = ""}
  end
end

return M
