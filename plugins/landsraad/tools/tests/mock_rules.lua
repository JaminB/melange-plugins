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
  TurnTime = {type = "int", min = 5000, max = 300000, unit = "ms", label = "Turn time"},
  WormHealth = {type = "int", min = 1, max = 1000, label = "Worm health"},
  RoundTime = {type = "int", min = 0, max = 3600000, unit = "ms", label = "Round time"},
  SuddenDeath = {type = "enum", min = 0, max = 2, label = "Sudden death",
    options = {{value = 0, label = "1 health"}, {value = 1, label = "Raise water"}, {value = 2, label = "Draw round"}}},
  Wins = {type = "int", min = 1, max = 9, label = "Rounds to win"},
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
      blurb = "Five minutes, then water. A long blurb that goes past two lines of the card on purpose."},
    {id = "sandtide/sandworms", title = "Sandworms", blurb = "The sand curse.", kind = "declared", mod = "sandtide",
      lock = {SuddenDeath = 1}, settings = {{key = "teamClockMs", type = "int", unit = "ms", step = 15000, min = 30000, max = 600000, default = 180000,
        label = "Team clock", help = "How long each team's sand lasts."}},
      presets = {{id = "quick", label = "Quick sands", values = {teamClockMs = 90000}}}},
  }
  local fields = {}
  for _, k in ipairs{"TurnTime", "WormHealth", "RoundTime", "SuddenDeath", "Wins"} do
    local f = copy(FIELDS[k])
    f.name = k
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

  function api.registry() return copy(registry) end
  function api.frontendScheme() return mock.rules.frontend or "FE.Scheme.Standard" end

  local function modeOf(id)
    for _, m in ipairs(modes) do if m.id == id then return m end end
  end

  -- the flat resolved values of a document
  local function flat(doc)
    local d = DEFAULTS[doc.mode]
    local out = {}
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
    return out
  end

  local function change(path, from, to)
    local kind, a, b = path:match("^(%a+)%.([^%.]+)%.?(.*)$")
    local c = {path = path, from = from, to = to}
    if kind == "scheme" then c.kind, c.key = "scheme", a
    elseif kind == "weapons" then c.kind, c.key, c.field = "weapon", a, b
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
    table.sort(keys)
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
      elseif type(v) ~= "number" or v < f.min or v > f.max then
        problems[#problems + 1] = {path = "scheme." .. k, code = "range", message = "out of range"}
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
    return copy(r.matchDoc), "0123456789abcdef", "draft"
  end
  function api.weapons() return {} end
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
    local h = string.format("%016x", #M.dump(doc) * 7919 + n)
    r.lobbyTable = {inLobby = true, owner = owner, hash16 = h, mode = doc.mode, modeTitle = (modeOf(doc.mode) or {}).title,
      changes = n, doc = copy(doc), members = copy(members or {}), holding = false, status = ""}
  end
end

return M
