-- Fakes for the AI tool tests: wum.json (encode/decode with the null and array tags), wum.rules (a small rules engine
-- with the real API's shapes: draft with rev, validate, resolve-ish, diff, explain, presets, lobby) and wum.web.tool
-- (declared names only, like the core).
local F = {}

local NULL = setmetatable({}, {__tostring = function() return "wum.json.null" end})
local ARR = {}

local function isArray(t)
  if getmetatable(t) == ARR then return true end
  return rawlen(t) > 0 and next(t, rawlen(t)) == nil
end

local function encode(v)
  local t = type(v)
  if v == NULL then return "null" end
  if t == "nil" then return "null" end
  if t == "boolean" or t == "number" then
    if t == "number" and v % 1 == 0 then return string.format("%d", v) end
    return tostring(v)
  end
  if t == "string" then
    return '"' .. v:gsub('[%c"\\]', function(c)
      if c == '"' then return '\\"' elseif c == "\\" then return "\\\\" end
      return string.format("\\u%04x", c:byte())
    end) .. '"'
  end
  if t == "table" then
    if isArray(v) then
      local out = {}
      for i = 1, #v do out[i] = encode(v[i]) end
      return "[" .. table.concat(out, ",") .. "]"
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = encode(tostring(k)) .. ":" .. encode(v[k]) end
    return "{" .. table.concat(out, ",") .. "}"
  end
  error("cannot encode " .. t)
end

local function decode(text)
  local pos = 1
  local function ws() pos = text:find("%S", pos) or #text + 1 end
  local value
  local function str()
    local out = {}
    pos = pos + 1
    while true do
      local c = text:sub(pos, pos)
      if c == '"' then pos = pos + 1 break end
      if c == "\\" then
        local n = text:sub(pos + 1, pos + 1)
        if n == "u" then out[#out + 1] = utf8.char(tonumber(text:sub(pos + 2, pos + 5), 16)) pos = pos + 6
        else out[#out + 1] = ({n = "\n", t = "\t", r = "\r"})[n] or n pos = pos + 2 end
      else out[#out + 1] = c pos = pos + 1 end
    end
    return table.concat(out)
  end
  function value()
    ws()
    local c = text:sub(pos, pos)
    if c == "{" then
      local t = {}
      pos = pos + 1
      ws()
      if text:sub(pos, pos) == "}" then pos = pos + 1 return t end
      while true do
        ws()
        local k = str()
        ws()
        pos = pos + 1
        t[k] = value()
        ws()
        local d = text:sub(pos, pos)
        pos = pos + 1
        if d == "}" then return t end
      end
    elseif c == "[" then
      local t = setmetatable({}, ARR)
      pos = pos + 1
      ws()
      if text:sub(pos, pos) == "]" then pos = pos + 1 return t end
      while true do
        t[#t + 1] = value()
        ws()
        local d = text:sub(pos, pos)
        pos = pos + 1
        if d == "]" then return t end
      end
    elseif c == '"' then return str()
    elseif text:sub(pos, pos + 3) == "true" then pos = pos + 4 return true
    elseif text:sub(pos, pos + 4) == "false" then pos = pos + 5 return false
    elseif text:sub(pos, pos + 3) == "null" then pos = pos + 4 return NULL end
    local num = text:match("^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
    pos = pos + #num
    return tonumber(num)
  end
  local ok, v = pcall(value)
  if not ok then return nil, tostring(v) end
  return v
end

F.json = {
  null = NULL,
  encode = function(v) local ok, r = pcall(encode, v) if ok then return r end return nil, r end,
  decode = decode,
  array = function(t) return setmetatable(t or {}, ARR) end,
}
F.decode = decode

local WEAPONS = {"Bazooka", "Grenade", "Airstrike", "SuperAirstrike", "BaseballBat", "FirePunch", "Prod", "Sheep", "Girder",
  "SkipGo", "HealthMystery"}
F.WEAPONS = WEAPONS

local function hash(text)
  local h = 5381
  for i = 1, #text do h = (h * 33 + text:byte(i)) % 0xFFFFFFFF end
  return string.format("%08x%08x", h, #text)
end

local function clone(v)
  if type(v) ~= "table" then return v end
  local t = {}
  for k, x in pairs(v) do t[k] = clone(x) end
  return setmetatable(t, getmetatable(v))
end

-- Installs the fakes into wum; returns the state table the tests poke.
function F.install(wum, opts)
  opts = opts or {}
  local S = {
    lobby = {inLobby = false, owner = true},
    draft = nil, draftRev = 0,
    active = false, status = nil, presets = {}, calls = {}, modes = {"vanilla/FE.Scheme.Standard", "sandtide/sandworms"},
  }
  wum.json = F.json

  local function validate(doc)
    if type(doc) ~= "table" then return false, {{path = "", code = "format", message = "not an object"}} end
    local problems = {}
    local function bad(path, code, msg) problems[#problems + 1] = {path = path, code = code, message = msg} end
    if doc.format ~= "melange-rules-1" then bad("format", "format", "wrong format") end
    local okMode = false
    for _, m in ipairs(S.modes) do if m == doc.mode then okMode = true end end
    if not okMode then bad("mode", "unknown_mode", "unknown mode") end
    for k, v in pairs(doc.scheme or {}) do
      if type(v) ~= "number" then bad("scheme." .. k, "type", "not a number")
      elseif k == "WormHealth" and (v < 1 or v > 1000) then bad("scheme." .. k, "range", "out of range") end
    end
    local known = {}
    for _, w in ipairs(WEAPONS) do known[w] = true end
    for k, w in pairs(doc.weapons or {}) do
      if k ~= "*" and not known[k] then bad("weapons." .. k, "unknown_weapon", "unknown weapon") end
      for f, v in pairs(w) do
        if f ~= "ammo" and f ~= "delay" and f ~= "crate" then bad("weapons." .. k .. "." .. f, "unknown_field", "unknown")
        elseif type(v) ~= "number" or (f == "delay" and (v < 0 or v > 20)) then bad("weapons." .. k .. "." .. f, "range", "bad") end
      end
    end
    if doc.teams ~= nil then
      local t = doc.teams
      if type(t) ~= "table" then bad("teams", "type", "must be an object") else
        for k, v in pairs(t) do
          if k == "worms" then
            if type(v) == "number" then
              if v < 1 or v > 8 then bad("teams.worms", "range", "out of range") end
            elseif type(v) == "table" and #v >= 1 and #v <= 4 then
              for i, x in ipairs(v) do
                if type(x) ~= "number" or x < 0 or x > 8 then bad("teams.worms[" .. i .. "]", "range", "out of range") end
              end
            else bad("teams.worms", "type", "a number or a list of up to 4") end
          elseif k == "spawns" then
            if v ~= "safe" and v ~= "engine" then bad("teams.spawns", "enum", "safe or engine") end
          else bad("teams." .. tostring(k), "unknown_field", "unknown field") end
        end
      end
    end
    for k in pairs(doc) do
      if not ({format = 1, mode = 1, scheme = 1, weapons = 1, mods = 1, teams = 1, name = 1, note = 1})[k] then bad(k, "unknown_field", "unknown key") end
    end
    if #problems > 0 then return false, problems end
    local weapons = {}
    for _, w in ipairs(WEAPONS) do
      local e = {2, 5, 0}
      local star, own = doc.weapons and doc.weapons["*"], doc.weapons and doc.weapons[w]
      for _, src in ipairs{star, own} do
        if src then
          if src.ammo then e[1] = src.ammo end
          if src.crate then e[2] = src.crate end
          if src.delay then e[3] = src.delay end
        end
      end
      weapons[w] = e
    end
    local resolved = {mode = doc.mode, scheme = clone(doc.scheme or {}), weapons = weapons}
    return true, {}, resolved, hash(encode(resolved))
  end

  local function flatten(doc)
    local out = {}
    doc = doc or {}
    out["mode"] = doc.mode
    for k, v in pairs(doc.scheme or {}) do out["scheme." .. k] = v end
    for k, w in pairs(doc.weapons or {}) do
      for f, v in pairs(w) do out["weapons." .. k .. "." .. f] = v end
    end
    return out
  end

  local function diff(a, b)
    S.calls[#S.calls + 1] = "diff"
    if type(a) ~= "table" then return nil, "invalid" end
    for _, doc in ipairs{a, b or a} do
      local ok, problems = validate(doc)
      if not ok then return nil, "invalid", problems end
    end
    local base = b and a or {mode = a.mode}
    local target = b or a
    local fa, fb = flatten(base), flatten(target)
    local keys = {}
    for k in pairs(fa) do keys[k] = true end
    for k in pairs(fb) do keys[k] = true end
    local list = {}
    for k in pairs(keys) do list[#list + 1] = k end
    table.sort(list)
    local rows = {}
    for _, k in ipairs(list) do
      if fa[k] ~= fb[k] then
        local kind = k == "mode" and "mode" or k:match("^(%a+)%.")
        kind = kind == "weapons" and "weapon" or kind
        local row = {kind = kind, path = k, key = k, from = fa[k], to = fb[k]}
        -- a weapon row is shaped like the core's: key = the weapon, field = ammo | delay | crate
        local w, f = k:match("^weapons%.([^%.]+)%.(%a+)$")
        if w then row.key, row.field = w, f end
        rows[#rows + 1] = row
      end
    end
    return rows, #rows
  end

  local R = {}
  wum.rules = R
  R.validate = validate
  R.diff = diff
  function R.explain(doc)
    local ok, problems = validate(doc)
    if not ok then return nil, "invalid", problems end
    local rows = diff(doc)
    local lines = {"Mode: " .. doc.mode, #rows .. " changes from the defaults:"}
    for _, r in ipairs(rows) do if r.path ~= "mode" then lines[#lines + 1] = "- " .. r.path .. " = " .. tostring(r.to) end end
    return table.concat(lines, "\n")
  end
  function R.draft() return S.draft and clone(S.draft) or nil, S.draftRev end
  function R.setDraft(doc, o)
    S.calls[#S.calls + 1] = "setDraft"
    if S.lobby.inLobby and not S.lobby.owner then return false, "not-host" end
    if o and o.baseRev and o.baseRev ~= S.draftRev then return false, "conflict", {rev = S.draftRev} end
    local ok, problems, _, h = validate(doc)
    if not ok then return false, "invalid", problems end
    S.draft, S.draftRev = clone(doc), S.draftRev + 1
    return true, S.draftRev, h
  end
  function R.lobby() return clone(S.lobby) end
  function R.isActive() return S.active end
  function R.active(on) if on ~= nil then S.active = on end return S.active end
  function R.setStatus(s) S.status = s return true end
  function R.registry()
    local modes = {}
    for _, m in ipairs(S.modes) do modes[#modes + 1] = {id = m, title = m:upper(), mod = m:match("^(%w+)/"), kind = "declared", available = true} end
    return {modes = modes, fields = {}, mods = {{id = "sandtide", name = "Sandtide", version = "1.1.0", enabled = true,
      match = {{key = "teamClockMs", type = "int", default = 180000, min = 30000, max = 600000, label = "Team clock"}}}}}
  end
  function R.schema()
    local scheme = {}
    for i = 1, 60 do scheme["Field" .. string.format("%02d", i)] = {type = "integer", description = string.rep("x", 300)} end
    return encode({
      type = "object", required = setmetatable({"format", "mode"}, ARR),
      properties = {
        format = {const = "melange-rules-1"}, mode = {type = "string", description = "mode id"},
        scheme = {type = "object", properties = scheme}, weapons = {type = "object", description = "weapons"},
        teams = {type = "object", description = "worms per team"},
      }})
  end
  local function slug(name) return (name:lower():gsub("[^%w]+", "-"):gsub("^-", ""):gsub("-$", "")) end
  R.presets = {}
  function R.presets.list()
    local out = {}
    for s, p in pairs(S.presets) do out[#out + 1] = {slug = s, name = p.name, mode = p.doc.mode, valid = true} end
    table.sort(out, function(a, b) return a.slug < b.slug end)
    return out
  end
  function R.presets.load(s)
    local p = S.presets[s]
    if not p then return nil, "not-found" end
    return clone(p.doc), p.name
  end
  function R.presets.save(name, doc, overwrite)
    local ok, problems = validate(doc)
    if not ok then return false, "invalid", problems end
    local s = slug(name)
    if S.presets[s] and not overwrite then return false, "exists" end
    S.presets[s] = {name = name, doc = clone(doc)}
    return true, s
  end
  function R.presets.delete(s)
    if not S.presets[s] then return false, "not-found" end
    S.presets[s] = nil
    return true
  end
  if opts.weapons then
    function R.weapons()
      local out = {}
      local tagsOf = {Bazooka = {"explosive", "ballistic"}, Airstrike = {"airstrike", "explosive"}, BaseballBat = {"melee"}, Girder = {"utility"}}
      for _, w in ipairs(WEAPONS) do
        out[#out + 1] = {key = w, name = w, kind = (w == "Girder" or w == "SkipGo") and "utility" or "weapon", tags = tagsOf[w] or {"explosive"}}
      end
      return out
    end
  end

  -- wum.web.tool: only the names the manifest declares
  S.tools = {}
  S.declared = {}
  wum.web = {tool = function(name, fn)
    if not S.declared[name] then error("tool '" .. tostring(name) .. "' is not declared in mcp/tools.json") end
    if S.tools[name] then error("tool '" .. name .. "' is already bound") end
    S.tools[name] = fn
  end}
  return S
end

return F
