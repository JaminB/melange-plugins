-- The documents Landsraad writes for 2, 3 and 4 human teams with per-team worm counts and no Mentats. The same steps ran
-- on Landsraad 1.2.0 to make v12_expected.lua; test_roster.lua holds 1.3 to it, so the documents (and so the hashes the
-- core derives from them) stay 1.2.0's. To make it again:
--   git show fcc0574:plugins/landsraad/mod/client/init.lua > old.lua
--   lua54_cli -e "package.path='tools/tests/?.lua'" tools/tests/v12_docs.lua old.lua > tools/tests/v12_expected.lua
local MW = require("mock_wum")
local dump = require("mock_rules").dump
local V = {}

local COUNTS = {{1, 1, 1, 1}, {2, 3, 4, 5}, {4, 4, 4, 4}, {5, 5, 5, 5}, {8, 8, 8, 8}, {8, 8, 0, 0}, {0, 6, 0, 2}, {8, 1, 8, 1}, {3, 2, 0, 0}}

-- Every step's teams member of the core's draft as "name = text", in order. slots: the mock core's worm ceiling (16 or 32).
function V.run(file, setup)
  local out = {}
  for _, slots in ipairs{16, 32} do
    for _, n in ipairs{0, 2, 3, 4} do       -- 0: offline
      for _, spawns in ipairs{"safe", "engine"} do
        local wum, mock = MW.new()
        wum._landsraadTest = {}
        mock.rules.maxSlots = slots
        mock.rules.draft = {format = "melange-rules-1", mode = "vanilla/FE.Scheme.Standard"}
        if setup then setup(wum, mock) end
        if n > 0 then
          local ms = {}
          for i = 1, n do ms[i] = {id = tostring(i), name = "p" .. i, owner = i == 1, host = i == 1, me = i == 1, self = i == 1, ack = "ok"} end
          mock.rules.lobby(true, mock.rules.draft, ms)
          mock.setLobby{members = ms, isHost = true, owner = "1"}
        end
        local _, ok, err = MW.load(file, wum)
        assert(ok, err)
        mock.frames(30)
        local T = wum._landsraadTest.ns.ST.TEAMS
        local function rec(step)
          mock.frames(120)
          local d = mock.rules.draft
          out[#out + 1] = string.format("%d/%d/%s/%s = %s", slots, n, spawns, step, dump(d) .. " -> " .. dump(wum.rules.resolve(d).teams or "absent"))
        end
        for k = 1, 8 do
          T.setAll(k)
          if k == 1 and spawns == "engine" then T.setSafe(false) end
          rec("all" .. k)
        end
        for _, c in ipairs(COUNTS) do
          for i = 1, 4 do T.setTeam(i, c[i]) end
          rec("t" .. table.concat(c))
        end
        T.setSafe(spawns ~= "safe") rec("flip")
        T.setSafe(spawns == "safe") rec("flop")
        T.reset() rec("reset")
      end
    end
  end
  return out
end

if arg and arg[1] then
  print("-- made by v12_docs.lua from Landsraad 1.2.0 (fcc0574); do not edit")
  print("return {")
  for _, l in ipairs(V.run(arg[1])) do print(string.format("  %q,", l)) end
  print("}")
end

return V
