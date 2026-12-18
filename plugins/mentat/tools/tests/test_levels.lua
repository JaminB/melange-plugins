local H = require("harness")
local _, _, ns = H.load()
local LEVELS = ns.LEVELS

local function copy(v)
  if type(v) ~= "table" then return v end
  local t = {}
  for k, x in pairs(v) do t[k] = copy(x) end
  return t
end

local CPU_DIGEST = 4192206441
local base = LEVELS.data
H.check(#base == 6, "6 levels")

-- the movement rules of stock: no forward jump at CPU 1, backflips at CPU 4, CPU 5 and God only
for i, want in ipairs{{false, false}, {true, false}, {true, false}, {true, true}, {true, true}, {true, true}} do
  local m = LEVELS.get(i).movement
  H.check(m.jump == want[1] and m.backflip == want[2], "movement rules of level " .. i)
end
-- God aims without error
for _, k in ipairs{"projectile", "direct", "directFirst", "strike", "walker", "rope", "flight"} do
  H.check(LEVELS.get(LEVELS.GOD).error[k] == 0, "God's error." .. k)
end
H.check(LEVELS.get(LEVELS.GOD).pacing.thinkMedianSec <= 3, "God thinks for 3 s or less")
H.check(LEVELS.get(0) == nil and LEVELS.get(7) == nil, "no other level")

-- each way a table can be bad is refused, with its path
local function bad(what, path, edit)
  local d = copy(base)
  edit(d)
  local ok, problems = LEVELS.load(d)
  H.check(not ok and table.concat(problems, "\n"):find(path, 1, true), what)
end
bad("missing key", "level 2.error.strike", function(d) d[2].error.strike = nil end)
bad("wrong type", "level 1.movement.jump", function(d) d[1].movement.jump = 1 end)
bad("out of range", "level 3.weights.ally", function(d) d[3].weights.ally = 1 end)
bad("NaN", "level 3.weights.kill", function(d) d[3].weights.kill = 0 / 0 end)
bad("unknown key", "level 4.pacing.nap", function(d) d[4].pacing.nap = 1 end)
bad("unknown group", "level 4.extra", function(d) d[4].extra = {} end)
bad("missing group", "level 5.search", function(d) d[5].search = nil end)
bad("unknown value", "level 6.awareness.unknown", function(d) d[6].awareness.unknown = "maybe" end)
bad("bad prior", "level 1.prior.item.Prod", function(d) d[1].prior.item.Prod = -1 end)
bad("a level short", "6 tables", function(d) d[6] = nil end)
H.check(LEVELS.data == base, "a refused table leaves the loaded one alone")

-- fix-god: God's crate is worth a little more than CPU5's, not a detour: 500 = 9.3 points (CPU5 3.6; the old 60000 was 33.3, half a
-- typical 70-point attack); and its own worms' loss counts three times over
do
  local god = LEVELS.get(LEVELS.GOD)
  H.check(god.weights.crate >= 300 and god.weights.crate <= 1000, "God's crate weight 300..1000: " .. god.weights.crate)
  local pts = ns.SCORE.C.crate * math.log(1 + god.weights.crate / 100, 10)
  H.check(pts > 7 and pts < 13, "God's crate is 7 to 13 points: " .. pts)
  H.check(god.weights.wormExchange >= 1.5, "God weighs its own loss at 2.5x")
  -- CPU1..CPU5 are untouched: a digest of every key of their tables (taken at mentat-1.0-fix-drown 18fa717)
  local function ser(v)
    if type(v) ~= "table" then return tostring(v) end
    local ks = {}
    for k in pairs(v) do ks[#ks + 1] = k end
    table.sort(ks, function(a, b) return tostring(a) < tostring(b) end)
    local out = {}
    for _, k in ipairs(ks) do out[#out + 1] = tostring(k) .. "=" .. ser(v[k]) end
    return "{" .. table.concat(out, ",") .. "}"
  end
  local s = ""
  for i = 1, 5 do s = s .. ser(LEVELS.get(i)) end
  local h = 5381
  for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
  H.check(h == CPU_DIGEST, "CPU1..CPU5 tables are unchanged (digest " .. h .. ")")
end

H.finish("levels")
