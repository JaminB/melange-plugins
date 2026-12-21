local H = require("harness")
local _, _, ns = H.load()
local LEVELS = ns.LEVELS

local function copy(v)
  if type(v) ~= "table" then return v end
  local t = {}
  for k, x in pairs(v) do t[k] = copy(x) end
  return t
end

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

H.finish("levels")
