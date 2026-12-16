-- The planner's recorded worlds (fixtures/plan): 52 turns of real matches on six maps, with the land's top surface on a 12 unit
-- grid, the routes of wum.game.nav() and every weapon's fields. What is under a roof is left out: a worm there is lifted on
-- top. The level of a snapshot is its number, 1 to 6 in turn.
local H = require("harness")
local DIR = "tools/tests/fixtures/plan/"
local M = {
  inLand = false,      -- true while the fake land works: its instructions are not the planner's
  own = 0,             -- KB of Lua memory in the recorded land and snapshots, which the game keeps outside Lua
}
local function memory()
  collectgarbage()
  collectgarbage()
  return collectgarbage("count")
end

local function read(name)
  local f = assert(io.open(DIR .. name, "rb"))
  local s = f:read("a")
  f:close()
  return s
end

local KINDS = {[0] = "walk", "drop", "jump", "backflip"}
local lands = {}

local function load(map)
  if lands[map] then return lands[map] end
  lands, M.own = {}, M.snapsOwn      -- one at a time
  local before = memory()
  local s = read(map .. ".bin")
  local l = {}
  local at
  l.nx, l.nz, l.cell, l.x0, l.z0, at = string.unpack("<I2I2fff", s)
  local h = {}
  for i = 1, l.nx * l.nz do
    local v
    v, at = string.unpack("<i2", s, at)
    h[i] = v == -9999 and -30 or v / 10
  end
  l.h = h
  M.own = M.own + memory() - before - #s / 1024      -- the file itself goes away
  local nav = {nodes = {}, links = {}}
  local n, m
  nav.cell, n, m, at = string.unpack("<fI4I4", s, at)
  for i = 1, n do
    local x, y, z
    x, y, z, at = string.unpack("<i2i2i2", s, at)
    nav.nodes[i] = {x / 10, y / 10, z / 10, 0}
  end
  for i = 1, m do
    local a, b, k, c
    a, b, k, c, at = string.unpack("<I2I2BI2", s, at)
    nav.links[i] = {a, b, KINDS[k], c}
  end
  l.nav = nav
  local nx, nz, cell, x0, z0 = l.nx, l.nz, l.cell, l.x0, l.z0
  function l.height(x, z)
    local fx, fz = (x - x0) / cell, (z - z0) / cell
    local ix, iz = fx // 1, fz // 1
    if ix < 0 or iz < 0 or ix >= nx - 1 or iz >= nz - 1 then return -1e9 end
    local i = math.tointeger(iz * nx + ix + 1)
    fx, fz = fx - ix, fz - iz
    local a = h[i] + (h[i + 1] - h[i]) * fx
    local b = h[i + nx] + (h[i + nx + 1] - h[i + nx]) * fx
    return a + (b - a) * fz
  end
  lands[map] = l
  return l
end

local function queries(land, water)
  local height = land.height
  local function sweep(p, v, a, maxMs)
    M.inLand = true
    local px, py, pz, vx, vy, vz, ax, ay, az = p.x, p.y, p.z, v.x, v.y, v.z, a.x, a.y, a.z
    local hit
    if py < height(px, pz) then
      hit = {t = 0, x = px, y = py, z = pz, inside = true}
    else
      local t, last = 0, maxMs or 10000
      while t < last do
        local wx, wy, wz = vx + ax * t, vy + ay * t, vz + az * t
        local dt = math.min(60, 6 / (math.sqrt(wx * wx + wy * wy + wz * wz) + 1e-3))
        local u = math.min(last, t + dt)
        local k = u * u / 2
        local x, y, z = px + vx * u + ax * k, py + vy * u + ay * k, pz + vz * u + az * k
        if y < height(x, z) then
          local lo, hi = t, u
          for _ = 1, 8 do
            local mid = (lo + hi) / 2
            local q = mid * mid / 2
            if py + vy * mid + ay * q < height(px + vx * mid + ax * q, pz + vz * mid + az * q) then hi = mid else lo = mid end
          end
          k = lo * lo / 2
          hit = {t = lo, x = px + vx * lo + ax * k, y = py + vy * lo + ay * k, z = pz + vz * lo + az * k}
          break
        end
        if y < water - 5 and not maxMs then break end
        t = u
      end
    end
    M.inLand = false
    return hit
  end
  local function normal(x, z)
    local gx = (height(x + 3, z) - height(x - 3, z)) / 6
    local gz = (height(x, z + 3) - height(x, z - 3)) / 6
    if gx ~= gx or math.abs(gx) > 1e3 or math.abs(gz) > 1e3 then gx, gz = 0, 0 end
    local l = math.sqrt(gx * gx + 1 + gz * gz)
    return -gx / l, 1 / l, -gz / l
  end
  local function ray(xa, ya, za, xb, yb, zb)
    M.inLand = true
    local dx, dy, dz = xb - xa, yb - ya, zb - za
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
    local t
    if ya < height(xa, za) then
      t = 0
    elseif dx == 0 and dz == 0 then
      local y = height(xa, za)
      if yb < y then t = (ya - y) / (ya - yb) end
    else
      local n = math.ceil(math.min(len, 4096) / 5)
      local step = math.min(len, 4096) / len / n
      for i = 1, n do
        local u = i * step
        if ya + dy * u < height(xa + dx * u, za + dz * u) then
          local lo, hi = u - step, u
          for _ = 1, 6 do
            local mid = (lo + hi) / 2
            if ya + dy * mid < height(xa + dx * mid, za + dz * mid) then hi = mid else lo = mid end
          end
          t = lo
          break
        end
      end
    end
    local nx, ny, nz
    if t then nx, ny, nz = normal(xa + dx * t, za + dz * t) end
    M.inLand = false
    return t, nx, ny, nz
  end
  return sweep, ray
end

-- The plugin, with the recorded weapons. Returns its namespaces and the mock.
function M.plugin()
  local wum, mock, ns = H.load(function(_, m)
    m.weapons = H.MW.jsonDecode(read("weapons.json"))
    m.registry.mods = {}
  end)
  M.ns, M.wum = ns, wum
  return ns, mock, wum
end

local before = memory()
M.snaps = H.MW.jsonDecode(read("snaps.json"))
M.snapsOwn = memory() - before

local function copy(v)
  if type(v) ~= "table" then return v end
  local t = {}
  for k, x in pairs(v) do t[k] = copy(x) end
  return t
end
M.copy = copy

function M.level(i) return (i - 1) % 6 + 1 end

-- Snapshot i as a fresh world. slice: see PHYS.queries. edit(snapshot) may change it first. raw: the plugin also gets the game's
-- own uncounted wum.game.landRay (the raw ray of the same land), as in the game: the flight search then does not spend the shots'
-- work on its looks. (Without it that search falls back to the counted world.ray. It is slow, so a test asks for it.)
function M.world(i, slice, edit, raw)
  local ns = M.ns
  local s = copy(M.snaps[i])
  if edit then edit(s) end
  local land = load(s.map)
  if not land.graph then land.graph = ns.NAV.index(land.nav, function() end) end
  local w = {water = s.water, gravity = s.gravity, slow = s.slow, wormGravity = s.wormGravity, fallRatio = s.fallRatio, wind = s.wind,
    assist = s.assist, worms = s.worms, mines = s.mines, drums = s.drums, crates = s.crates, ammo = s.ammo, turnMs = s.turnMs,
    line = s.line, clock = s.clock, human = {}, nav = land.graph, slice = slice}
  for t, h in pairs(s.human) do w.human[tonumber(t:sub(2))] = h end
  for _, r in ipairs(w.worms) do
    local y = land.height(r.pos.x, r.pos.z)
    if y > r.pos.y - 0.3 then r.pos.y = y + 0.3 end
  end
  local sweep, ray = queries(land, s.water)
  ns.PHYS.queries(w, sweep, ray)
  if M.wum then M.wum.game.landRay = raw and ray or nil end
  return ns.WORLD.finish(w, s.me)
end

-- Runs fn in a coroutine to its end. Returns its result and how many slices it took. each(co): before every slice.
function M.run(fn, each)
  local co, n = coroutine.create(fn), 0
  while true do
    if each then each(co) end
    local ok, r = coroutine.resume(co)
    n = n + 1
    if not ok then error(tostring(r) .. "\n" .. debug.traceback(co), 0) end
    if coroutine.status(co) == "dead" then return r, n end
  end
end

return M
