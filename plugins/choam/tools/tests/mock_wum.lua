-- A fake `wum` for CHOAM's offline tests (plain Lua 5.4, run by tools/tests/run_tests.py with lua54_cli). Built on
-- Holo's mock: same frame loop, events, timers, config, storage, hotkeys, draw recorders, input regions and game
-- state, minus the media, peer and lobby fakes CHOAM does not use, plus wum.json (null, array, object, decode) and a
-- wum.net fake that replays fixtures.
--
--   local MW = require("mock_wum")
--   local wum, mock = MW.new()          -- also wum._mock == mock
--   wum._choamTest = {}                 -- optional: the header then hands the namespaces over
--   local env, ok, err = MW.load("mod/client/init.lua", wum)   -- runs CHOAM in a sandbox-like environment
--   local ns = wum._choamTest.ns        -- U, CFG, DATA, CMD, ... once the header ran
--
-- Knobs and recorders on `mock` (as in Holo's mock): frame(dt), frames(n, dt), emit(name, payload), emitNow, setTurn,
-- setUI, setOnline, drawCalls(), drawOf(name), click(x, y, button), hotkey(keys), hotkeys(), window, instructionCount,
-- logs and logsOf(level), now, storageData, configValues, mock.focused(), mock.pointerActive().
--
-- Scene and keyboard (the shell's tests): mock.scene ("menu" | "match" | ...; inMatch follows it), mock.setScene(sc)
-- (also emits melange.scene), mock.key(name[, {ctrl, shift, alt}]) and mock.type(text) deliver melange.input.key and
-- .char only while the mod holds focus (as core does), and Esc ends focus and the pointer after it is delivered;
-- mock.press(x, y[, {double}]), mock.move(x, y) and mock.release(x, y) drive a held mouse button (the release goes
-- to the region that took the press, as in core). pointer(true) outside a match answers false, "unavailable", and
-- a turn of this machine's player (setTurn{mine = true}) ends pointer mode, as core does.
--
-- Network, `mock.net`:
--   net.loadFixtures(dir)     reads dir/index.json: [{"source", "path" (a Lua pattern on the request path), "file"
--                             (JSON of the decoded data tree, null as wum.json.null), "decode"?}, ...]
--   net.fixture(source, pathPattern, data | function(req) -> data | nil, errtable)
--   net.failNext(source, {error = "rate", ...})    the next request to that source fails
--   net.delay                 frames between fetch and its callback (default 1: delivered on the next mock.frame)
--   net.requests              array of every accepted request {id, source, path, query, decode, ttl, priority}
--   net.setAvailable(true | false, reason)         what wum.net.available() answers (default true)
--   net.sourceState[id] = "ok" | "needs-key" | ...  what wum.net.sources() reports (default "ok")
--   net.flush()               delivers everything queued now
--   net.mintLinks = true      mint link ids for the https items of an "rss" answer, as core does; net.links[id] = URL
--
-- Time is virtual. mock.frame(dt) advances it, then delivers queued events (as the game does, at the next frame),
-- net results, runs due timers, and runs the draw callbacks of the "hud" and "screen" stages, in that order.
-- mock.epoch + mock.now is the fake os.time(); inside the sandbox os.clock() is mock.now.

local M = {}
M.null = setmetatable({}, {__tostring = function() return "null" end})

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
  -- With a mock, os.time() and os.clock() follow the virtual clock (os.time(table) stays the real conversion).
  local mock = wum._mock
  env.os = {
    time = function(t)
      if t ~= nil or not mock then return os.time(t) end
      return mock.epoch + math.floor(mock.now)
    end,
    clock = function() return mock and mock.now or os.clock() end,
    date = os.date,
  }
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

local function deepcopy(v)
  if type(v) ~= "table" or v == M.null then return v end
  local t = {}
  for k, x in pairs(v) do t[k] = deepcopy(x) end
  return t
end
M.deepcopy = deepcopy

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
    elseif s:sub(pos, pos + 3) == "null" then pos = pos + 4; return M.null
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

local function readFile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

local function hotkeyValid(keys)
  if type(keys) ~= "string" then return false end
  if keys:match("^F%d+$") then return true end
  return keys:find("Ctrl", 1, true) or keys:find("Shift", 1, true) or keys:find("Alt", 1, true)
end

function M.new(opts)
  opts = opts or {}
  local mock = {now = 0, epoch = 1795000000, window = {1920, 1080}, logs = {},
    instructionCount = 0, music = {requested = false}, storageData = {}, configValues = {}}
  local wum = {_mock = mock}
  mock.wum = wum

  ---------------------------------------------------------------- log
  wum.log = {}
  for _, level in ipairs{"debug", "info", "warn", "error"} do
    wum.log[level] = function(...)
      local parts = table.pack(...)
      for i = 1, parts.n do parts[i] = tostring(parts[i]) end
      mock.logs[#mock.logs + 1] = {level, table.concat(parts, "\t", 1, parts.n)}
      if opts.echoLog then io.stderr:write("[" .. level .. "] " .. mock.logs[#mock.logs][2] .. "\n") end
    end
  end
  function mock.logsOf(level)
    local out = {}
    for _, l in ipairs(mock.logs) do if l[1] == level then out[#out + 1] = l[2] end end
    return out
  end

  ---------------------------------------------------------------- events
  local subs, queue, nextHandle = {}, {}, 0
  wum.events = {}
  function wum.events.on(name, fn)
    nextHandle = nextHandle + 1
    subs[#subs + 1] = {h = nextHandle, name = name, fn = fn}
    return nextHandle
  end
  function wum.events.off(h)
    for i, s in ipairs(subs) do
      if s.h == h then table.remove(subs, i); return true end
    end
    return false
  end
  local function deliver(name, payload)
    local copy = {}
    for i, s in ipairs(subs) do copy[i] = s end
    for _, s in ipairs(copy) do
      if s.name == name then s.fn(deepcopy(payload) or {}, name) end
    end
  end
  function wum.events.emit(name, t)
    if name:sub(1, 10) ~= "mod.choam." then name = "mod.choam." .. name end
    queue[#queue + 1] = {name, deepcopy(t)}
  end
  function mock.emit(name, payload) queue[#queue + 1] = {name, deepcopy(payload)} end
  function mock.emitNow(name, payload) deliver(name, payload) end

  ---------------------------------------------------------------- timers
  local timers = {}
  wum.timers = {}
  function wum.timers.after(sec, fn)
    nextHandle = nextHandle + 1
    timers[#timers + 1] = {h = nextHandle, due = mock.now + sec, fn = fn}
    return nextHandle
  end
  function wum.timers.every(sec, fn)
    nextHandle = nextHandle + 1
    timers[#timers + 1] = {h = nextHandle, due = mock.now + sec, every = sec, fn = fn}
    return nextHandle
  end
  function wum.timers.cancel(h)
    for i, t in ipairs(timers) do
      if t.h == h then table.remove(timers, i); return true end
    end
    return false
  end

  ---------------------------------------------------------------- config (defaults from mod/spice.json)
  local spice = readFile(opts.spice or "mod/spice.json")
  local declared = {}
  if spice then
    for _, s in ipairs(jsonDecode(spice).settings or {}) do declared[s.key] = s end
  end
  mock.declared = declared
  wum.config = {}
  function wum.config.get(key)
    local v = mock.configValues[key]
    if v ~= nil then return v end
    local d = declared[key]
    return d and d.default
  end
  function wum.config.set(key, value)
    local d = declared[key]
    if not d then error("unknown setting '" .. tostring(key) .. "'") end
    if d.type == "int" then
      assert(math.type(value) == "integer", "setting '" .. key .. "' needs an integer")
      assert((not d.min or value >= d.min) and (not d.max or value <= d.max), "setting '" .. key .. "' out of range")
    elseif d.type == "bool" then assert(type(value) == "boolean", "setting '" .. key .. "' needs a boolean")
    elseif d.type == "enum" then
      local ok = false
      for _, o in ipairs(d.options) do ok = ok or o == value end
      assert(ok, "setting '" .. key .. "': '" .. tostring(value) .. "' is not an option")
    end
    mock.configValues[key] = value
  end

  ---------------------------------------------------------------- storage
  wum.storage = {}
  function wum.storage.get(k) return deepcopy(mock.storageData[k]) end
  function wum.storage.set(k, v) mock.storageData[k] = deepcopy(v) end
  function wum.storage.remove(k) mock.storageData[k] = nil end
  function wum.storage.keys()
    local out = {}
    for k in pairs(mock.storageData) do out[#out + 1] = k end
    table.sort(out)
    return out
  end

  ---------------------------------------------------------------- ui (only what CHOAM uses)
  local hotkeys = {}
  wum.ui = {}
  function wum.ui.hotkey(keys, fn)
    if not hotkeyValid(keys) then error("hotkey '" .. tostring(keys) .. "' needs Ctrl, Shift or Alt") end
    if mock.hotkeyRefuse and mock.hotkeyRefuse[keys] then error("hotkey '" .. keys .. "' is taken") end
    nextHandle = nextHandle + 1
    hotkeys[#hotkeys + 1] = {h = nextHandle, keys = keys, fn = fn}
    return nextHandle
  end
  function wum.ui.remove(h)
    for i, hk in ipairs(hotkeys) do
      if hk.h == h then table.remove(hotkeys, i); return true end
    end
    return true
  end
  function wum.ui.panel(id, title, fn, open) nextHandle = nextHandle + 1; return nextHandle end
  function wum.ui.menu(path, fn, o) nextHandle = nextHandle + 1; return nextHandle end
  function mock.hotkey(keys)
    local n = 0
    for _, hk in ipairs({table.unpack(hotkeys)}) do
      if hk.keys == keys then hk.fn(); n = n + 1 end
    end
    return n
  end
  function mock.hotkeys()
    local out = {}
    for _, hk in ipairs(hotkeys) do out[#out + 1] = hk.keys end
    return out
  end

  ---------------------------------------------------------------- render + draw
  wum.render = {windowSize = function() return mock.window[1], mock.window[2] end}

  local drawOn = {hud = {}, screen = {}, world = {}, worldLate = {}}
  local calls, lastCalls = {}, {}
  local clipDepth = 0
  local nextTex, nextFont = 100, 0
  wum.draw = {}
  local function recorder(name, check)
    wum.draw[name] = function(...)
      if check then check(...) end
      calls[#calls + 1] = {fn = name, args = table.pack(...), clip = clipDepth}
      return true
    end
  end
  for _, n in ipairs{"hudRect", "hudLine", "hudText", "hudImage", "hudImageUV", "hudNine"} do recorder(n) end
  -- The batched calls of Melange 0.18 (opts.noBatch leaves them out, an older core), checked like the core does: a flat
  -- array of numbers in the right multiple, a positive width, and per-rect colours matching the rect count.
  -- mock.validateBatch = false skips the element checks (they run in Lua here, in C in the core), for cost tests.
  mock.validateBatch = true
  local function flat(t, mult, what, cap)
    assert(type(t) == "table", what .. ": table expected")
    local n = #t
    if not mock.validateBatch then return n end
    for i = 1, n do assert(type(t[i]) == "number", what .. ": number expected at " .. i) end
    for k in pairs(t) do assert(math.type(k) == "integer" and k >= 1 and k <= n, what .. ": not a flat array") end
    assert(n % mult == 0, what .. ": count " .. n .. " is not a multiple of " .. mult)
    assert(n // mult <= cap, what .. ": too many")
    return n
  end
  local function colour(c, what)
    assert(type(c) == "number" or type(c) == "string", what .. ": colour expected")
  end
  if not opts.noBatch then
    recorder("hudPolyline", function(pts, color, width, o)
      local n = flat(pts, 2, "hudPolyline", 8192)
      assert(n >= 4, "hudPolyline: at least 2 points")
      colour(color, "hudPolyline")
      assert(width == nil or width > 0, "hudPolyline: width")
      if o then
        for k in pairs(o) do
          assert(({join = 1, cap = 1, closed = 1, outline = 1, outlineWidth = 1})[k], "hudPolyline: option " .. k)
        end
      end
    end)
    recorder("hudSegments", function(segs, color, width)
      flat(segs, 4, "hudSegments", 16384)
      colour(color, "hudSegments")
      assert(width == nil or width > 0, "hudSegments: width")
    end)
    recorder("hudRects", function(rects, colors, o)
      local n = flat(rects, 4, "hudRects", 16384)
      if type(colors) == "table" then
        assert(#colors == n // 4, "hudRects: " .. #colors .. " colours for " .. n // 4 .. " rects")
      else
        colour(colors, "hudRects")
      end
      if o then
        for k in pairs(o) do assert(({outline = 1, outlineWidth = 1})[k], "hudRects: option " .. k) end
      end
    end)
    recorder("hudTris", function(verts, o)
      if o and o.format == "xy" then flat(verts, 6, "hudTris", 49152)
      else flat(verts, 9, "hudTris", 49152) end
    end)
  end
  function wum.draw.texture(rel, o)
    if mock.missingTextures and mock.missingTextures[rel] then return nil, "missing file" end
    nextTex = nextTex + 1
    mock.textures = mock.textures or {}
    mock.textures[nextTex] = {rel = rel, opts = o}
    return nextTex
  end
  function wum.draw.font(png, json)
    nextFont = nextFont + 1
    if nextFont > 4 then return nil, "too many fonts" end
    mock.fonts = mock.fonts or {}
    mock.fonts[nextFont] = {png = png, json = json}
    return nextFont
  end
  -- Roughly 0.5 em per character, one line high.
  function wum.draw.textSize(text, size, o)
    return #tostring(text) * (size or 16) * 0.5, size or 16
  end
  function wum.draw.hudClip(x0, y0, x1, y1)
    assert(clipDepth < 4, "hudClip nests 4 deep")
    clipDepth = clipDepth + 1
    calls[#calls + 1] = {fn = "hudClip", args = table.pack(x0, y0, x1, y1), clip = clipDepth}
  end
  function wum.draw.hudClipEnd()
    if clipDepth > 0 then clipDepth = clipDepth - 1 end
    calls[#calls + 1] = {fn = "hudClipEnd", args = table.pack(), clip = clipDepth}
  end
  -- Draws a player: returns the contained picture rectangle, or nil with no frame (mock.hasFrame = false).
  function wum.draw.media(player, x0, y0, x1, y1, o)
    calls[#calls + 1] = {fn = "media", args = table.pack(player, x0, y0, x1, y1, o), clip = clipDepth}
    if mock.hasFrame == false then return nil end
    local st = player and player._st
    local aspect = st and st.aspect or 16 / 9
    local w, h = x1 - x0, y1 - y0
    local pw, ph = w, w / aspect
    if ph > h then pw, ph = h * aspect, h end
    local px, py = x0 + (w - pw) / 2, y0 + (h - ph) / 2
    return px, py, px + pw, py + ph
  end
  function wum.draw.on(stage, fn)
    assert(drawOn[stage], "unknown stage " .. tostring(stage))
    nextHandle = nextHandle + 1
    table.insert(drawOn[stage], {h = nextHandle, fn = fn})
    return nextHandle
  end
  function wum.draw.off(handle)
    for _, list in pairs(drawOn) do
      for i, d in ipairs(list) do
        if d.h == handle then table.remove(list, i); return true end
      end
    end
    return false
  end
  function mock.drawCalls() return lastCalls end
  -- Helpers to look at the calls: mock.drawOf("hudText") -> list.
  function mock.drawOf(name)
    local out = {}
    for _, c in ipairs(lastCalls) do if c.fn == name then out[#out + 1] = c end end
    return out
  end

  ---------------------------------------------------------------- input
  local regions, lastRegions = {}, {}
  local pointerOn, focusOn = false, false
  mock.groups = {"InGame"}
  mock.cursorPos = {0, 0}
  wum.input = {}
  function wum.input.groups() return deepcopy(mock.groups) end
  function wum.input.binding(msg) return mock.bindings and mock.bindings[msg] end
  function wum.input.region(id, x0, y0, x1, y1, o)
    assert(type(id) == "string" and #id <= 64, "region id")
    if mock.regionBusy then return false, "busy" end
    regions[#regions + 1] = {id = id, x0 = x0, y0 = y0, x1 = x1, y1 = y1, opts = o}
    return true
  end
  function wum.input.hover()
    local x, y = mock.cursorPos[1], mock.cursorPos[2]
    for i = #lastRegions, 1, -1 do
      local r = lastRegions[i]
      if x >= r.x0 and x < r.x1 and y >= r.y0 and y < r.y1 then return r.id end
    end
  end
  function wum.input.cursor()
    if mock.cursorSource then return mock.cursorPos[1], mock.cursorPos[2], mock.cursorSource end
    if pointerOn then return mock.cursorPos[1], mock.cursorPos[2], "pointer" end
    if mock.scene ~= "match" and mock.frontendCursor then return mock.cursorPos[1], mock.cursorPos[2], "frontend" end
  end
  function wum.input.pointer(on, o)
    if on and mock.pointerUnavailable then return false, "unavailable" end
    if on and mock.strictPointer and mock.scene ~= "match" then return false, "unavailable" end
    pointerOn = on and true or false
    mock.pointerOpts = o
    return true
  end
  function wum.input.pointerActive() return pointerOn end
  function wum.input.focus(on)
    if on and mock.focusBusy then return false, "busy" end
    focusOn = on and true or false
    return true
  end
  function wum.input.setOptions() return true end
  function mock.pointerActive() return pointerOn end
  function mock.focused() return focusOn end
  function mock.regions() return lastRegions end
  function mock.regionAt(x, y)
    for i = #lastRegions, 1, -1 do
      local r = lastRegions[i]
      if x >= r.x0 and x < r.x1 and y >= r.y0 and y < r.y1 then return r end
    end
  end
  -- One key press (down, then up) to the focused mod; Esc then ends focus and pointer mode, as core does.
  function mock.key(name, mods)
    if not focusOn then return false end
    mods = mods or {}
    local e = {key = name, down = true, ctrl = mods.ctrl or false, shift = mods.shift or false, alt = mods.alt or false}
    deliver("melange.input.key", e)
    local up = deepcopy(e)
    up.down = false
    deliver("melange.input.key", up)
    if name == "ESCAPE" then
      focusOn = false
      pointerOn = false
    end
    return true
  end
  -- Characters typed (one melange.input.char each), to the focused mod only.
  function mock.type(text)
    if not focusOn then return false end
    for _, cp in utf8.codes(text) do deliver("melange.input.char", {text = utf8.char(cp)}) end
    return true
  end
  local heldRegion = nil
  function mock.press(x, y, o)
    mock.cursorPos = {x, y}
    local r = mock.regionAt(x, y)
    if not r then return nil end
    heldRegion = r.id
    deliver("melange.input.mouse", {region = r.id, button = "left", down = true, x = x, y = y,
      double = o and o.double or nil})
    return r.id
  end
  function mock.move(x, y) mock.cursorPos = {x, y} end
  function mock.release(x, y)
    mock.cursorPos = {x or mock.cursorPos[1], y or mock.cursorPos[2]}
    if not heldRegion then return nil end
    local id = heldRegion
    heldRegion = nil
    deliver("melange.input.mouse", {region = id, button = "left", down = false, x = mock.cursorPos[1],
      y = mock.cursorPos[2]})
    return id
  end
  -- A click is a consent for 2 s (the real rule of wum.media.install).
  local gestureUntil = -1
  function mock.gesture(on) gestureUntil = on and mock.now + 2 or -1 end
  function mock.click(x, y, button)
    mock.cursorPos = {x, y}
    for i = #lastRegions, 1, -1 do
      local r = lastRegions[i]
      if x >= r.x0 and x < r.x1 and y >= r.y0 and y < r.y1 then
        gestureUntil = mock.now + 2
        deliver("melange.input.mouse", {region = r.id, button = button or "left", down = true, x = x, y = y})
        deliver("melange.input.mouse", {region = r.id, button = button or "left", down = false, x = x, y = y})
        return r.id
      end
    end
  end


  ---------------------------------------------------------------- wum.json (the part CHOAM reads)
  local netPump
  local ARRAY, OBJECT = {}, {}
  wum.json = {null = M.null}
  function wum.json.array(t) return setmetatable(t or {}, ARRAY) end
  function wum.json.object(t) return setmetatable(t or {}, OBJECT) end
  function wum.json.decode(s)
    local ok, v = pcall(jsonDecode, s)
    if not ok then return nil, tostring(v) end
    return v
  end

  ---------------------------------------------------------------- wum.net (a fake that replays fixtures)
  local net = {fixtures = {}, queue = {}, requests = {}, links = {}, nextId = 0, delay = 1, sourceState = {}, failures = {},
    available = true, reason = nil}
  mock.net = net
  local declaredSources, sourceList = {}, {}
  if spice then
    for _, id in ipairs((jsonDecode(spice).network or {}).sources or {}) do
      declaredSources[id] = true
      sourceList[#sourceList + 1] = id
    end
  end
  net.declared = declaredSources

  function net.setAvailable(ok, reason) net.available, net.reason = ok and true or false, reason end

  function net.fixture(source, pattern, data)
    net.fixtures[#net.fixtures + 1] = {source = source, pattern = pattern, data = data}
  end

  function net.loadFixtures(dir)
    local idx = readFile(dir .. "/index.json")
    assert(idx, "no fixture index in " .. dir)
    for _, e in ipairs(jsonDecode(idx)) do
      local text = readFile(dir .. "/" .. e.file)
      assert(text, "missing fixture file " .. e.file)
      net.fixture(e.source, e.path, jsonDecode(text))
    end
  end

  function net.failNext(source, err)
    net.failures[source] = err
  end

  local function deliverOne(item)
    local req = item.req
    local fail = net.failures[req.source]
    local res
    if fail then
      net.failures[req.source] = nil
      res = deepcopy(fail)
      res.ok = false
    else
      for _, f in ipairs(net.fixtures) do
        if f.source == req.source and req.path:find(f.pattern) then
          local data, err = f.data, nil
          if type(data) == "function" then data, err = data(req) end
          if data ~= nil then
            res = {ok = true, status = 200, data = deepcopy(data), fetchedAt = mock.epoch + math.floor(mock.now),
              age = 0, cached = false, stale = false, bytes = 0, source = req.source}
            if req.decode == "text" then res.body, res.data = res.data, nil end
            -- net.mintLinks: as core, every https item link of a decoded feed gets a session link id (item.linkId and
            -- res.linkIds). Off by default, so fixtures keep the ids they carry.
            if net.mintLinks and req.decode == "rss" and type(res.data) == "table" and type(res.data.items) == "table" then
              res.linkIds = {}
              for _, it in ipairs(res.data.items) do
                if type(it) == "table" and type(it.link) == "string" and it.link:sub(1, 8) == "https://" then
                  net.links[#net.links + 1] = it.link
                  it.linkId = #net.links
                  res.linkIds[it.link] = it.linkId
                end
              end
            end
          else
            res = err or {ok = false, error = "status", status = 404, message = "fixture gave nothing"}
          end
          break
        end
      end
      res = res or {ok = false, error = "network", message = "no fixture for " .. req.source .. " " .. req.path}
    end
    item.fn(res)
  end

  function net.flush()
    local q = net.queue
    net.queue = {}
    for _, item in ipairs(q) do
      if not item.cancelled then deliverOne(item) end
    end
  end

  netPump = function()
    local keep = {}
    local due = {}
    for _, item in ipairs(net.queue) do
      item.wait = item.wait - 1
      if item.wait <= 0 then due[#due + 1] = item else keep[#keep + 1] = item end
    end
    net.queue = keep
    for _, item in ipairs(due) do
      if not item.cancelled then deliverOne(item) end
    end
  end

  wum.net = {}
  function wum.net.available()
    if net.available then return true end
    return false, net.reason or "disabled"
  end
  function wum.net.sources()
    local out = {}
    for _, id in ipairs(sourceList) do
      out[#out + 1] = {id = id, name = id, host = id .. ".example", state = net.sourceState[id] or "ok",
        needsKey = false, hasKey = false, needsContact = false, hasContact = false, attribution = "", tos = "",
        risk = "low", allowed = true}
    end
    return out
  end
  function wum.net.fetch(source, req, fn)
    if type(source) ~= "string" or type(req) ~= "table" or type(fn) ~= "function" then
      error("bad argument to wum.net.fetch")
    end
    if not declaredSources[source] then return nil, "undeclared" end
    if not net.available then return nil, net.reason or "disabled" end
    local st = net.sourceState[source]
    if st == "needs-key" then return nil, "needs-key" elseif st == "needs-contact" then return nil, "needs-contact" end
    if type(req.path) ~= "string" then return nil, "path" end
    local pending = 0
    for _, item in ipairs(net.queue) do if not item.cancelled then pending = pending + 1 end end
    if pending >= 16 then return nil, "busy" end
    net.nextId = net.nextId + 1
    local r = {id = net.nextId, source = source, path = req.path, query = deepcopy(req.query or {}),
      decode = req.decode or "json", ttl = req.ttl, priority = req.priority or "normal"}
    net.requests[#net.requests + 1] = r
    net.queue[#net.queue + 1] = {req = r, fn = fn, wait = net.delay}
    return r.id
  end
  function wum.net.cancel(id)
    for _, item in ipairs(net.queue) do
      if item.req.id == id and not item.cancelled then item.cancelled = true; return true end
    end
    return false
  end
  function wum.net.pasteKey() return nil, "gesture" end
  function wum.net.clearKey() return nil, "gesture" end
  function wum.net.setContact() return nil, "gesture" end
  function wum.net.openLink() return nil, "gesture" end
  function wum.net.stats() return {requests = #net.requests, hits = 0, bytes = 0, inFlight = #net.queue, perSource = {}} end

  ---------------------------------------------------------------- audio
  local suppressed = false
  wum.audio = {
    ready = function() return true end,
    load = function(rel) return 1 end,
    play = function() return 1 end,
    stop = function() return true end,
    stopAll = function() return 0 end,
    music = {
      available = function() return not mock.musicUnavailable end,
      suppress = function(on, o)
        if mock.musicUnavailable then return nil, "unavailable" end
        suppressed = on and true or false
        mock.music = {requested = suppressed, fade = o and o.fade}
        return true
      end,
      suppressed = function() return suppressed, suppressed end,
    },
  }

  ---------------------------------------------------------------- game
  local turn, ui, online = nil, {}, false
  mock.scene = "menu"
  mock.worms, mock.teams = {}, {}
  wum.game = {}
  function wum.game.online() return online end
  function wum.game.scene() return mock.scene end
  function wum.game.inMatch() return mock.scene == "match" end
  function wum.game.worms() return deepcopy(mock.worms) end
  function wum.game.teams() return deepcopy(mock.teams) end
  function mock.setScene(sc)
    mock.scene = sc
    if sc ~= "match" then pointerOn = false end
    mock.emit("melange.scene", {scene = sc})
  end
  function wum.game.turn() return deepcopy(turn) end
  function wum.game.ui()
    return {weaponPanel = ui.weaponPanel or false, pause = ui.pause or false, readyIntro = ui.readyIntro or false,
      feCursor = ui.feCursor or false, attract = ui.attract or false}
  end
  function mock.setOnline(b) online = b and true or false end
  function mock.setTurn(t)
    turn = deepcopy(t)
    if turn and turn.mine then pointerOn = false end
    if turn then
      turn.index = turn.index or 1
      turn.phase = turn.phase or "turn"
      mock.emit("melange.turn", {index = turn.index, team = turn.team, worm = turn.worm, mine = turn.mine or false,
        ai = turn.ai or false, online = online})
    end
  end
  function mock.setUI(t)
    local changed = false
    for k, v in pairs(t) do
      if ui[k] ~= v then changed = true end
      ui[k] = v
    end
    if changed then
      mock.emit("melange.ui", {weaponPanel = ui.weaponPanel or false, pause = ui.pause or false,
        readyIntro = ui.readyIntro or false})
    end
  end

  ---------------------------------------------------------------- the frame loop
  local frameCount = 0
  local function runDue()
    local due = {}
    for _, t in ipairs(timers) do if t.due <= mock.now + 1e-9 then due[#due + 1] = t end end
    for _, t in ipairs(due) do
      if t.every then t.due = t.due + math.max(t.every, 1e-9) else wum.timers.cancel(t.h) end
      t.fn()
    end
  end

  function mock.frame(dt)
    dt = dt or 1 / 60
    mock.now = mock.now + dt
    frameCount = frameCount + 1
    local count = 0
    debug.sethook(function() count = count + 100 end, "", 100)
    local ok, err = pcall(function()
      deliver("melange.frame", {frame = frameCount})
      local q = queue
      queue = {}
      for _, e in ipairs(q) do deliver(e[1], e[2]) end
      netPump()
      runDue()
      regions = {}
      calls, clipDepth = {}, 0
      for _, stage in ipairs{"hud", "screen"} do
        for _, d in ipairs({table.unpack(drawOn[stage])}) do d.fn(stage) end
      end
      lastCalls, lastRegions = calls, regions
    end)
    debug.sethook()
    mock.instructionCount = count
    if not ok then error(err, 0) end
  end

  function mock.frames(n, dt) for _ = 1, n do mock.frame(dt) end end

  return wum, mock
end

return M
