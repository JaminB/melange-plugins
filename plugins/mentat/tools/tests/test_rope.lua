-- ROPE: the swing model against swings recorded in the real game, and the search, the script and the stances on made-up land.
local H = require("harness")
local _, _, ns = H.load()
local ROPE, PHYS = ns.ROPE, ns.PHYS
local check = H.check
local FIX = dofile("tools/tests/fixtures/rope_swings.lua")
local KG = ROPE.kg()

local function parse(row)
  local u, L, th, om, x, y, z = row:match("(%-?%d+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+)")
  return {u = tonumber(u), L = tonumber(L), th = tonumber(th), om = tonumber(om), x = tonumber(x), y = tonumber(y), z = tonumber(z)}
end

do   -- the formula follows recorded swings tick by tick (length changes, pumps, damping)
  for _, run in ipairs(FIX) do
    local rows = {}
    for i, r in ipairs(run.rows) do rows[i] = parse(r) end
    local s = {ax = run.anchor[1], ay = run.anchor[2], az = run.anchor[3], yaw = run.yaw, L = rows[1].L, th = rows[1].th, om = rows[1].om}
    local worst, worstOm, pumped, changed, bounced, clean = 0, 0, 0, 0, 0, 0
    for i = 2, #rows do
      local r = rows[i]
      local dl = r.L < s.L - 1e-3 and -1 or r.L > s.L + 1e-3 and 1 or 0
      if dl ~= 0 then changed = changed + 1 end
      if r.u ~= 0 then pumped = pumped + 1 end
      ROPE.step(s, r.u, dl, KG)
      if math.abs(s.om - r.om) > 1e-4 or math.abs(s.th - r.th) > 1e-4 then
        bounced = bounced + 1                  -- the worm or the rope hit land: the game reverses the swing (om = -0.9 om); not modelled
        s.th, s.om = r.th, r.om
      else
        local p = ROPE.where(s)
        worst = math.max(worst, math.sqrt((p.x - r.x) ^ 2 + (p.y - r.y) ^ 2 + (p.z - r.z) ^ 2))
        worstOm = math.max(worstOm, math.abs(s.om - r.om))
        clean = clean + 1
      end
    end
    check(clean > 600, run.name .. ": most ticks are free of collisions: " .. clean .. " clean, " .. bounced .. " reversed")
    check(worst < 0.05, run.name .. ": the worm is within 0.05 units of the record on " .. clean .. " ticks: " .. worst)
    check(worstOm < 2e-5, run.name .. ": om is within 2e-5: " .. worstOm)
    check(pumped > 20 or run.name ~= "f2", run.name .. " has pumps in it")
  end
end

-- A flat world with the ground at y = 0, and a ceiling-like land block overhead where the test wants an anchor.
local function world(ceiling)
  local w = {water = -1000, gravity = -0.00025, worms = {}}
  function w.ray(x0, y0, z0, x1, y1, z1)
    -- a slab of land at y >= ceiling.y over x in [ceiling.x0, ceiling.x1]
    if not ceiling then return nil end
    local best
    for i = 0, 200 do
      local u = i / 200
      local x, y = x0 + (x1 - x0) * u, y0 + (y1 - y0) * u
      if y >= ceiling.y and x >= ceiling.x0 and x <= ceiling.x1 then best = u break end
    end
    return best, 0, -1, 0
  end
  function w.sweep(p, v, a, maxMs)
    local t = 0
    while t < (maxMs or 10000) do
      t = t + 5
      local x, y, z = p.x + v.x * t + a.x * t * t / 2, p.y + v.y * t + a.y * t * t / 2, p.z + v.z * t + a.z * t * t / 2
      if y <= 0 then return {t = t, x = x, y = 0, z = z} end
    end
  end
  w.pause = function() end
  return w
end

do   -- a hook and its state: the worm hangs where it stood (within the snap the game makes)
  local w = world({y = 250, x0 = -1e9, x1 = 1e9})
  local s = ROPE.hook(w, {x = 0, y = 0, z = 0}, math.pi / 2, 1.0)
  check(s ~= nil, "a hook finds the ceiling")
  local p = ROPE.where(s)
  check(math.abs(s.L - math.sqrt(s.ax ^ 2 + s.ay ^ 2 + s.az ^ 2)) < 1e-6, "its length is the distance from the feet")
  check(math.sqrt(p.x ^ 2 + (p.y) ^ 2 + p.z ^ 2) < 10, "the worm's place at attach is near its feet: " .. p.x .. " " .. p.y .. " " .. p.z)
  check(ROPE.hook(w, {x = 0, y = 0, z = 0}, 0, -0.9) == nil, "an aim under the lowest the worm can take is refused")
  local far = world({y = 5000, x0 = -1e9, x1 = 1e9})
  check(ROPE.hook(far, {x = 0, y = 0, z = 0}, 0, 1.0) == nil, "land beyond 450 units is no anchor")
end

do   -- the search: to a place ahead, with a landing the engine would not hurt, and a script that plays it
  local w = world({y = 260, x0 = 80, x1 = 400})
  local feet = {x = 0, y = 0, z = 0}
  local best
  for _, pitch in ipairs{0.5, 0.65, 0.8, 0.95, 1.1} do
    local s = ROPE.hook(w, feet, math.pi / 2, pitch)
    if s then
      local f = ROPE.free(s, ROPE.K.lag, KG)
      local found = ROPE.search(f, {x = 230, y = 0, z = 0}, {kg = KG, g = w.gravity, maxT = 700, keep = 1})
      if found[1] and (not best or found[1].err < best.err) then best = found[1] best.s0 = f best.pitch = pitch end
    end
  end
  check(best ~= nil, "a swing reaches a place 230 units ahead")
  check(best and best.err < 6, "and to within 6 units: " .. tostring(best and best.err))
  check(best and best.vy > -0.27, "landing slower than the engine hurts: " .. tostring(best and best.vy))
  -- the script reproduces the plan when it is played through the formula again
  local steps = ROPE.script(best.s0, best.pol, KG, best.t)
  local last = steps[#steps]
  check(last[1] == "FireUtil" and last.at == best.t, "the script ends with the let-go at its tick")
  for _, st in ipairs(steps) do check(st.ticks >= 1 and st.at >= 0, "a step has a length") end
  -- play the steps: key held at tick i
  local held = {}
  for _, st in ipairs(steps) do
    for i = st.at, st.at + st.ticks - 1 do held[i] = held[i] or {}; held[i][st[1]] = true end
  end
  local s = ROPE.copy(best.s0)
  for i = 0, best.t - 1 do
    local h = held[i] or {}
    local u = h.RopeForward and 1 or h.RopeBackward and -1 or 0
    ROPE.step(s, u, h.RopeShorten and -1 or 0, KG)
  end
  local p, v = ROPE.letgo(s, 0, 0, KG)
  check(math.abs(p.x - best.p.x) < 1e-6 and math.abs(v.y - best.v.y) < 1e-9, "playing the script gives the plan's let-go state")
end

do   -- fewer than 64 steps even for a long pump
  local w = world({y = 260, x0 = 80, x1 = 400})
  local s = ROPE.free(ROPE.hook(w, {x = 0, y = 0, z = 0}, math.pi / 2, 0.8), 3, KG)
  local steps = ROPE.script(s, {n = 250, from = 0}, KG, 600)
  check(#steps <= 20, "a long pump is a few steps: " .. #steps)
end

do   -- the closed loop's pieces: policies that keep the rope long enough, a first part without the let-go
  check(#ROPE.policiesFor({L = 300}) == #ROPE.POLICIES, "every policy without a refused shorten")
  for _, pol in ipairs(ROPE.policiesFor({L = 300}, true)) do check(pol.short == nil, "noShort: no shorten at all") end
  local w = world({y = 260, x0 = 80, x1 = 400})
  local s = ROPE.free(ROPE.hook(w, {x = 0, y = 0, z = 0}, math.pi / 2, 0.8), 3, KG)
  local part = ROPE.script(s, {n = 100, from = 20, short = 20}, KG, 20, true)
  check(#part == 1 and part[1][1] == "RopeShorten" and part[1].ticks == 20, "the first part of a lift is the shorten alone")
  for _, st in ipairs(part) do check(st[1] ~= "FireUtil", "a first part has no let-go") end
  -- a search never lets go from a rope it shortened under the minimum
  local found = ROPE.search(s, {x = 150, y = 0, z = 0}, {kg = KG, g = w.gravity, maxT = 500, keep = 5, pols = {{n = 0, from = 60, short = 60}}})
  for _, c in ipairs(found) do local x = ROPE.copy(s)
    for i = 0, c.t - 1 do ROPE.step(x, 0, i < 60 and -1 or 0, KG) end
    check(x.L >= ROPE.K.minRelease, "no let-go under the minimum: " .. x.L) end
end

do   -- reach: a swing under a ceiling is clear to the end; one that runs into a wall stops before it
  local w = world({y = 260, x0 = 80, x1 = 400})
  local s = ROPE.free(ROPE.hook(w, {x = 0, y = 0, z = 0}, math.pi / 2, 0.8), 3, KG)
  local pol = {n = 0, from = 40, short = 40}
  check(ROPE.reach(w, s, pol, KG, 200) == 200, "clear under the ceiling")
  local wall = world({y = 260, x0 = 80, x1 = 400})
  local ray0 = wall.ray
  wall.ray = function(x0, y0, z0, x1, y1, z1)
    if (x0 - 150) * (x1 - 150) <= 0 and math.max(y0, y1) < 200 then return 0.5, -1, 0, 0 end
    return ray0(x0, y0, z0, x1, y1, z1)
  end
  local r, kind = ROPE.reach(wall, s, pol, KG, 600)
  check(r < 600 and kind == "way", "a wall at x = 150 stops the swing: " .. r .. " " .. tostring(kind))
  local found = ROPE.search(s, {x = 300, y = 0, z = 0}, {kg = KG, g = w.gravity, maxT = 600, keep = 1, pols = {pol}, limits = {[pol] = r}})
  for _, c in ipairs(found) do check(c.t <= r, "no let-go after the swing is blocked") end
end

H.finish("rope")
