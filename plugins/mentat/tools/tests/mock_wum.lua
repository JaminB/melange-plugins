-- A fake `wum` for Mentat's offline tests (plain Lua 5.4, run by tools/tests/run_tests.py with lua54_cli).
--
--   local MW = require("mock_wum")
--   local wum, mock = MW.new()                        -- mock: the knobs and recorders below
--   local env, ok, err = MW.load("mod/client/init.lua", wum)
--   local ns = wum._mentatTest.ns                     -- the namespace tables (U, LEVELS, ...)
--
--   mock.advance(sec)     virtual time: runs the timers that fall due, in order
--   mock.logs             array of {level, text}; mock.logsOf(level) -> texts
--   mock.registry         what wum.rules.registry() returns: Mentat's aiCatalog, read from mod/spice.json in the form
--                         core gives it (src/lua/wum_rules.cpp). Set it to nil for "no registry yet".
--   mock.emit(name, p)    sends an event to the subscribers
--   mock.weapons          {container = {field = value}}: what wum.game.weapon reads; mock.weaponRows: wum.rules.weapons()
--   mock.worms, mock.turn, mock.ui, mock.notes, mock.testing   what the reads of those names return
--   mock.stored           wum.storage; mock.env: the mod's environment
--   mock.methods          wum.web.method by full name; mock.published: what went out on wum.web.channel
--   mock.faults           errors that escaped a callback: the real game disables a callback after 3

local M = {}

local ENV_GLOBALS = {"assert", "error", "ipairs", "next", "pairs", "pcall", "xpcall", "rawequal", "rawget", "rawlen",
  "rawset", "select", "tonumber", "tostring", "type", "getmetatable", "setmetatable", "_VERSION"}

-- The sandbox environment of the real game: base functions, string (no dump), table, math, utf8, coroutine and
-- three os functions. No load, require, io, debug.
function M.sandboxEnv(wum)
  local env = {}
  for _, k in ipairs(ENV_GLOBALS) do env[k] = _G[k] end
  env.string = setmetatable({dump = nil}, {__index = string})
  for k, v in pairs(string) do if k ~= "dump" then env.string[k] = v end end
  env.table, env.math, env.utf8, env.coroutine = table, math, utf8, coroutine
  env.os = {time = os.time, clock = os.clock, date = os.date}
  env.collectgarbage = function(opt, ...)
    assert(opt == nil or opt == "collect" or opt == "count" or opt == "step", "collectgarbage option")
    return collectgarbage(opt, ...)
  end
  env.print = function(...) wum.log.info(...) end
  env.wum = wum
  env._G = env
  return env
end

-- Loads a Lua file the way the game loads a mod entry: one chunk in a sandbox environment. Returns env, ok, err
-- (the chunk's own errors are returned, not raised).
function M.load(path, wum)
  local f = assert(io.open(path, "rb"))
  local src = f:read("a")
  f:close()
  assert(src:sub(1, 3) ~= "\239\187\191", "BOM in " .. path)
  local env = M.sandboxEnv(wum)
  local fn = assert(load(src, "@" .. path, "t", env))
  local ok, err = pcall(fn)
  return env, ok, err
end

-- A small JSON reader, enough for spice.json (objects, arrays, strings, numbers, booleans, null).
local function jsonDecode(s)
  local pos = 1
  local function ws() pos = s:find("%S", pos) or #s + 1 end
  local value
  local function str()
    local out, i = {}, pos + 1
    while true do
      local c = s:sub(i, i)
      if c == '"' then pos = i + 1; return table.concat(out) end
      if c == "\\" then
        local n = s:sub(i + 1, i + 1)
        local map = {n = "\n", t = "\t", r = "\r", b = "\b", f = "\f"}
        if n == "u" then out[#out + 1] = utf8.char(tonumber(s:sub(i + 2, i + 5), 16)); i = i + 6
        else out[#out + 1] = map[n] or n; i = i + 2 end
      else out[#out + 1] = c; i = i + 1 end
    end
  end
  function value()
    ws()
    local c = s:sub(pos, pos)
    if c == "{" then
      local t = {}
      pos = pos + 1
      ws()
      if s:sub(pos, pos) == "}" then pos = pos + 1; return t end
      while true do
        ws()
        local k = str()
        ws(); assert(s:sub(pos, pos) == ":", "json: expected ':'"); pos = pos + 1
        t[k] = value()
        ws()
        local d = s:sub(pos, pos); pos = pos + 1
        if d == "}" then return t end
        assert(d == ",", "json: expected ','")
      end
    elseif c == "[" then
      local t = {}
      pos = pos + 1
      ws()
      if s:sub(pos, pos) == "]" then pos = pos + 1; return t end
      while true do
        t[#t + 1] = value()
        ws()
        local d = s:sub(pos, pos); pos = pos + 1
        if d == "]" then return t end
        assert(d == ",", "json: expected ','")
      end
    elseif c == '"' then return str()
    elseif s:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
    elseif s:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
    elseif s:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil
    else
      local num = s:match("^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
      assert(num and #num > 0, "json: bad value at " .. pos)
      pos = pos + #num
      return math.tointeger(tonumber(num)) or tonumber(num)
    end
  end
  return value()
end
M.jsonDecode = jsonDecode

function M.spice()
  local f = assert(io.open("mod/spice.json", "rb"))
  local s = f:read("a")
  f:close()
  return jsonDecode(s)
end

-- wum.rules.registry().ai[1] for a manifest, as core builds it.
function M.catalogue(spice)
  local c = {mod = spice.id, version = spice.version, levels = {}, personas = {}}
  for i, l in ipairs(spice.aiCatalog.levels) do c.levels[i] = {level = l.level, label = l.label, god = l.level == 6} end
  for i, p in ipairs(spice.aiCatalog.personas) do
    local names = p.names or {}
    c.personas[i] = {id = p.id, label = p.label, speech = p.speech, teamNames = names.teams or {},
      wormNames = names.worms or {}, cosmetics = p.cosmetics or {}, hidden = p.hidden == true}
  end
  return c
end

function M.new()
  local mock = {now = 0, logs = {}, faults = {}}
  local wum = {_mentatTest = {}, log = {}, timers = {}, rules = {}}
  for _, level in ipairs{"debug", "info", "warn", "error"} do
    wum.log[level] = function(...)
      local parts = table.pack(...)
      for i = 1, parts.n do parts[i] = tostring(parts[i]) end
      mock.logs[#mock.logs + 1] = {level, table.concat(parts, "\t", 1, parts.n)}
    end
  end
  function mock.logsOf(level)
    local out = {}
    for _, l in ipairs(mock.logs) do if l[1] == level then out[#out + 1] = l[2] end end
    return out
  end

  local timers, nextHandle = {}, 0
  function wum.timers.after(sec, fn)
    nextHandle = nextHandle + 1
    timers[#timers + 1] = {h = nextHandle, due = mock.now + sec, fn = fn}
    return nextHandle
  end
  function mock.advance(sec)
    local stop = mock.now + sec
    while true do
      local best
      for i, t in ipairs(timers) do
        if t.due <= stop and (not best or t.due < timers[best].due) then best = i end
      end
      if not best then break end
      local t = table.remove(timers, best)
      mock.now = t.due
      local ok, err = pcall(t.fn)
      if not ok then mock.faults[#mock.faults + 1] = err end
    end
    mock.now = stop
  end

  mock.registry = {ai = {M.catalogue(M.spice())}, teams = {maxTeams = 4, aiReady = false}}
  function wum.rules.registry() return mock.registry end
  mock.weapons, mock.weaponRows, mock.worms, mock.turn, mock.ui, mock.notes, mock.stored = {}, {}, {}, {}, {}, {}, {}
  function wum.rules.weapons() return mock.weaponRows end
  function wum.testing() return mock.testing == true end
  wum.game = {
    worms = function() return mock.worms end,
    turn = function() return mock.turn end,
    ui = function() return mock.ui end,
    activeWorm = function() return mock.turn.worm end,
    notes = function(mod) return mock.notes[mod] or {} end,
    weapon = function(name)
      local f = mock.weapons[name]
      if not f then return nil, "unknown weapon" end
      return {name = name, get = function(_, field) return f[field] end}
    end,
  }
  local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
  end
  wum.storage = {
    get = function(k) return copy(mock.stored[k]) end,
    set = function(k, v) mock.stored[k] = copy(v) end,
  }
  mock.methods, mock.published = {}, {}
  wum.web = {
    method = function(name, fn) mock.methods["mod.mentat." .. name] = fn end,
    channel = function(name)
      return {publish = function(_, t) mock.published[#mock.published + 1] = copy(t) end,
        subscribers = function() return 1 end, name = "mod.mentat." .. name}
    end,
  }
  local subs = {}
  wum.events = {on = function(name, fn) subs[#subs + 1] = {name, fn} return #subs end}
  function mock.emit(name, p)
    for _, sub in ipairs(subs) do
      if sub[1] == name then
        local ok, err = pcall(sub[2], p, name)
        if not ok then mock.faults[#mock.faults + 1] = err end
      end
    end
  end
  return wum, mock
end

return M
