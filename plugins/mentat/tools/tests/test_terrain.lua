-- TERRAIN, the phone's map: what it casts, what it sends, and how it follows the land (Melange docs/phone-protocol.md).
local H = require("harness")
local check = H.check

local ABC = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local function decode(s)
  local out = {}
  for k = 1, #s, 4 do
    local n = 0
    for c = k, k + 3 do n = n << 6 | (ABC:find(s:sub(c, c), 1, true) - 1) end
    out[#out + 1], out[#out + 2], out[#out + 3] = n >> 16, n >> 8 & 255, n & 255
  end
  return out
end

-- Land 1680 x 840 units: a plateau at y 100 for x < 840, nothing east of it, and a hole where a shell lands.
local function match(phone)
  local g = {rays = 0, inFrame = 0, most = 0, holes = {}, refuse = false}
  local wum, mock, ns = H.load(function(w, m)
    m.registry.mods = {}
    if phone then m.notes.mentat = {["team.2"] = {persona = "companion", level = 3, seed = 7}} end
    w.game.match = function() return {matchSerial = 5, landMin = {x = 0, y = -61, z = 0}, landMax = {x = 1680, y = 300, z = 840}} end
    w.game.landRay = function(x0, y0, z0, x1, y1, z1)
      g.rays, g.inFrame = g.rays + 1, g.inFrame + 1
      if g.refuse then return nil, "budget" end
      assert(x0 == x1 and z0 == z1 and y0 > y1, "a ray straight down")
      if x0 >= 840 then return nil end
      local y = 100
      for _, h in ipairs(g.holes) do
        if (x0 - h.x) ^ 2 + (z0 - h.z) ^ 2 < h.r ^ 2 then y = h.y end
      end
      return (y0 - y) / (y0 - y1), 0, 1, 0
    end
  end)
  g.wum, g.mock, g.ns = wum, mock, ns
  function g.frames(n)
    for _ = 1, n do
      g.inFrame = 0
      mock.emit("melange.frame", {})
      g.most = math.max(g.most, g.inFrame)
    end
  end
  function g.read(p) return mock.methods["mod.mentat.terrain"](p or {}) end
  return g
end

do -- nothing is mapped without a phone team
  local g = match(false)
  g.frames(50)
  check(g.rays == 0 and g.read().ready == false, "no phone team, no rays")
end

do
  local g = match(true)
  g.refuse = true
  g.frames(3)
  check(g.read().ready == false, "not ready while refused")
  g.refuse = false
  g.frames(600)
  local r = g.read()
  check(r.ready and r.cols % 3 == 0 and r.cols == 168 and r.rows == 84 and r.cell == 10, "the grid's size")
  check(g.most <= 128, "at most 128 rays a frame: " .. g.most)
  check(r.from == 0 and #r.data == r.cols // 3 * 4 * r.rows and #r.data <= 37632, "every row, and it fits a frame")
  local h = decode(r.data)
  local function at(i, j) return h[j * r.cols + i + 1] end
  local function y(v) return r.base + (v - 1) * r.step end
  check(math.abs(y(at(3, 3)) - 100) <= r.step, "the plateau's height")
  check(at(100, 3) == 0 and at(167, 83) == 0, "no land to the east")
  check(g.read({map = r.map, have = r.rev}).data == nil, "nothing new")
  check(g.read({map = "1:1", have = r.rev}).from == 0, "another map: everything")

  -- a shell: nothing until the land has settled, then only its rows
  g.holes[#g.holes + 1] = {x = 205, z = 305, r = 40, y = 20}
  g.mock.emit("Land.NewShape", {radius = 40, pos = {205, 100, 305}})
  g.frames(10)
  check(g.read({map = r.map, have = r.rev}).data == nil, "not before it has settled")
  g.frames(40)
  local u = g.read({map = r.map, have = r.rev})
  check(u.rev > r.rev and u.data and u.from >= 25 and u.from <= 27 and #u.data // (r.cols // 3 * 4) <= 12, "the crater's rows")
  local uh = decode(u.data)
  check(math.abs(y(uh[(30 - u.from) * r.cols + 20 + 1]) - 20) <= r.step, "the crater's floor")

  -- land that changes without the event: found by going round
  g.holes[#g.holes + 1] = {x = 505, z = 705, r = 20, y = 250}
  local seen = u.rev
  g.frames(168 * 84 // 32 + 5)
  local v = g.read({map = r.map, have = seen})
  check(v.data and v.from <= 70 and v.from + #v.data // (r.cols // 3 * 4) > 70, "a girder is found")
  check(g.most <= 128, "the budget holds: " .. g.most)

  g.mock.emit("melange.match.end", {})
  check(g.read().ready == false, "forgotten with the match")
end

do -- rows left uncommitted by one match do not reach the next map
  local g = match(true)
  local high = 840
  local of = g.wum.game.match
  g.wum.game.match = function()
    local m = of()
    m.landMax.z = high
    return m
  end
  g.frames(600)
  g.holes[#g.holes + 1] = {x = 205, z = 705, r = 100, y = 20}
  g.mock.emit("Land.NewShape", {radius = 100, pos = {205, 100, 705}})
  for _ = 1, 60 do
    g.frames(1)
    if g.inFrame > 64 then break end     -- the patch has begun, and is not done
  end
  g.mock.emit("melange.match.end", {})
  high = 420
  g.frames(600)
  local r = g.read()
  check(r.ready and r.rows == 42, "a smaller map after")
  g.holes[#g.holes + 1] = {x = 205, z = 205, r = 40, y = 20}
  g.mock.emit("Land.NewShape", {radius = 40, pos = {205, 100, 205}})
  g.frames(50)
  check(#g.mock.faults == 0 and g.read({map = r.map, have = r.rev}).data ~= nil, "and it follows its land: " .. tostring(g.mock.faults[1]))
end

H.finish("terrain")
