-- Writes fixtures/plan/exhaustive.txt: what the best plan of each recorded world scores, by trying everything. Run it again when
-- the solver, the score, the stances or the levels' weights change (a few minutes; lua54_cli, in the plugin folder):
--   lua54_cli -e "package.path = [[tools/tests/?.lua]]" tools/tests/plan_exhaustive.lua
-- Two numbers print one range of the worlds instead, so that several can run at once.
local PW = require("plan_world")
local ns = PW.plugin()
local from, to = tonumber(arg[1]), tonumber(arg[2])
local out = {}
for i = from or 1, math.min(to or #PW.snaps, #PW.snaps) do
  local best = ns.PLAN.exhaustive(PW.world(i), {level = PW.level(i), persona = "neutral"})
  local row = string.format("%d %.3f %s %s %s", i, best and best.score or 0, best and best.item.name or "-", best and best.target.id or "-",
    best and best.stance.id or "-")
  if from then print(row) else out[#out + 1] = row end
end
if not from then
  local f = assert(io.open("tools/tests/fixtures/plan/exhaustive.txt", "wb"))
  f:write(table.concat(out, "\n"), "\n")
  f:close()
end
