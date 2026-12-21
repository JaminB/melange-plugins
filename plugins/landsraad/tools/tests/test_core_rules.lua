-- mock_rules against the real core. The core (Melange 0.19) cannot run in lua54_cli, so the expected values below are the
-- vectors of the core's own selftests, copied with their source:
--   tests/rules_doc_selftest.cpp  Teams()   (validate: path, code, min/max, allowed; resolve; teams::Plan)
--   src/lua/wum_rules.cpp         RulesTeamPlan (argument forms, errors), src/rules/report.cpp (the diff order and keys)
--   src/rules/teams_plan.cpp      Plan (the 16-worm cap), re-run here as a reference over every combination
-- A drift of the mock from these would break the Landsraad tests silently, so this file pins it.
local H = require("harness")
local check = H.check
local MW = require("mock_wum")
local dump = require("mock_rules").dump
local wum = MW.new()
local rules = wum.rules
local MODE = "vanilla/FE.Scheme.Standard"
local function doc(teams) return {format = "melange-rules-1", mode = MODE, teams = teams} end

-- validate: the problems of rules_doc_selftest.cpp, with the paths as the core writes them (entries 0-based)
local function expectBad(teams, path, code, what, min, max)
  local ok, p = rules.validate(doc(teams))
  local h = p and p[1]
  check(ok == false and #p == 1 and h.path == path and h.code == code,
    what .. ": expected " .. code .. " at " .. path .. ", got " .. (h and (h.path .. "/" .. h.code) or tostring(ok)) .. " x" .. tostring(p and #p))
  if min and h then check(h.min == min and h.max == max, what .. ": range " .. min .. ".." .. max) end
  return h
end
expectBad({worms = 0}, "teams.worms", "range", "scalar 0", 1, 8)
expectBad({worms = 9}, "teams.worms", "range", "scalar 9", 1, 8)
expectBad({worms = {1, 9}}, "teams.worms[1]", "range", "entry 9", 0, 8)
expectBad({worms = {-1}}, "teams.worms[0]", "range", "entry -1", 0, 8)
expectBad({worms = {1, 1, 1, 1, 1}}, "teams.worms", "range", "five entries", 1, 4)
expectBad({worms = {}}, "teams.worms", "range", "empty array", 1, 4)
expectBad({worms = {1.5}}, "teams.worms[0]", "type", "fractional entry")
expectBad({worms = "8"}, "teams.worms", "type", "string worms")
expectBad({worms = 2.5}, "teams.worms", "type", "fractional scalar")
local h = expectBad({spawns = "fast"}, "teams.spawns", "enum", "bad spawns")
check(h and h.allowed and h.allowed[1] == "safe" and h.allowed[2] == "engine", "enum lists safe and engine")
expectBad({spawns = true}, "teams.spawns", "enum", "bool spawns")
expectBad({spwans = "safe"}, "teams.spwans", "unknown_field", "unknown teams key")
expectBad({8}, "teams", "type", "teams as an array")
expectBad(8, "teams", "type", "teams as a number")
do
  local d = doc({worms = 9})
  d.scheme = {TurnTime = 4000}
  local ok, p = rules.validate(d)
  local seen = {}
  for _, x in ipairs(p) do seen[x.path] = x.code end
  check(ok == false and #p == 2 and seen["teams.worms"] == "range" and seen["scheme.TurnTime"] == "range", "teams problems add to the others")
end
for _, good in ipairs{{}, {worms = 8}, {worms = {8, 6}}, {worms = {0, 0, 3}}, {spawns = "safe"}, {spawns = "engine"},
  {worms = 4, spawns = "engine"}, {worms = {0, 0, 0, 0}, spawns = "engine"}} do
  check(rules.validate(doc(good)) == true, "valid: " .. dump(good))
end

-- resolve: the canonical member (padded array, absent when it changes nothing)
local function resolved(teams)
  local r = rules.resolve(doc(teams))
  return r and r.teams
end
local function show(t) return t and ("spawns=" .. t.spawns .. (t.worms and (" worms=" .. table.concat(t.worms, ",")) or "")) or "absent" end
check(show(resolved(nil)) == "absent", "no teams member: absent")
check(show(resolved({worms = 8})) == "spawns=safe worms=8,8,8,8", "worms 8: " .. show(resolved({worms = 8})))
check(show(resolved({worms = {8, 6}})) == "spawns=safe worms=8,6,0,0", "a short array is padded with 0")
check(show(resolved({worms = {0, 0, 3}})) == "spawns=safe worms=0,0,3,0", "0 entries are kept")
check(show(resolved({spawns = "safe"})) == "spawns=safe", "{spawns:safe} alone is kept")
check(show(resolved({})) == "spawns=safe", "an empty teams member means safe spawns")
check(show(resolved({worms = 4, spawns = "engine"})) == "spawns=engine worms=4,4,4,4", "engine spawns with worms is kept")
for _, noop in ipairs{{spawns = "engine"}, {spawns = "engine", worms = {0, 0, 0, 0}}, {spawns = "engine", worms = {0}}} do
  check(resolved(noop) == nil, "no-op teams resolves to absent")
end
check(show(resolved({worms = {0, 0}, spawns = "safe"})) == "spawns=safe", "all-0 worms with safe spawns is just safe spawns")

-- teamPlan: PlanText of rules_doc_selftest.cpp (counts, clamped, total), through the Lua binding
local function plan(teams, n, lobby)
  local p = rules.teamPlan(teams, n, lobby)
  return table.concat(p.counts, "/") .. (p.clamped and " clamped " or " ") .. p.total
end
check(plan({worms = {8, 8}}, 2) == "8/8 16", "8/8 stays")
check(plan({worms = 8}, 3) == "6/5/5 clamped 16", "8/8/8 -> 6/5/5: " .. plan({worms = 8}, 3))
check(plan({worms = 8}, 4) == "4/4/4/4 clamped 16", "8/8/8/8 -> 4/4/4/4")
check(plan({worms = {8, 3, 3, 2}}, 4) == "8/3/3/2 16", "8/3/3/2 stays")
check(plan({worms = {0, 0}}, 2, {4, 4}) == "4/4 8", "0 keeps the lobby's count")
check(plan({worms = {7, 1, 8}}, 3) == "7/1/8 16", "7/1/8 is exactly 16")
check(plan({worms = {8, 8, 8}}, 2) == "8/8 16", "entries past nTeams are ignored")
check(plan({worms = {0, 5, 0}}, 3, {3, 8, 2}) == "3/5/2 10", "mixed lobby and document")
check(plan({worms = {0, 0, 0, 0}}, 4, {8, 8, 8, 8}) == "4/4/4/4 clamped 16", "the lobby's own counts are clamped too")
check(plan({worms = {0}}, 1) == "1 1", "no lobby counts: at least 1")
check(plan({worms = {0, 0}}, 2, {0, 0}) == "1/1 2", "a lobby count of 0 is held to 1")
check(plan({worms = {0, 0}}, 2, {20, 3}) == "8/3 11", "a lobby count over 8 is held to 8")
do
  -- the reference loop of teams_plan.cpp: every 2..4-team combination of counts 1..8
  local function ref(w)
    local c, total = {}, 0
    for i, x in ipairs(w) do c[i] = x; total = total + x end
    while total > 16 do
      local big = 1
      for i = 2, #c do if c[i] >= c[big] then big = i end end
      if c[big] <= 1 then break end
      c[big] = c[big] - 1; total = total - 1
    end
    return table.concat(c, "/")
  end
  local bad = 0
  for n = 2, 4 do
    local w = {}
    local function rec(i)
      if i > n then
        local p = rules.teamPlan({worms = w}, n)
        local sum = 0
        for _, x in ipairs(w) do sum = sum + x end
        if table.concat(p.counts, "/") ~= ref(w) or p.total ~= math.min(sum, 16) or p.clamped ~= (sum > 16) then bad = bad + 1 end
        return
      end
      for x = 1, 8 do w[i] = x; rec(i + 1) end
    end
    rec(1)
  end
  check(bad == 0, "every count combination follows the 16-worm rule: " .. bad .. " off")
end
-- the argument forms of RulesTeamPlan: a document, a teams table, a document without teams; errors
do
  local p = rules.teamPlan(doc({worms = {5, 5}}), 3, {0, 0, 2})
  check(table.concat(p.counts, "/") == "5/5/2", "a document works")
  p = rules.teamPlan({format = "melange-rules-1", mode = MODE}, 2, {3, 4})
  check(table.concat(p.counts, "/") == "3/4", "a document without teams: the lobby's counts")
  p = rules.teamPlan({}, 2, {3, 4})
  check(table.concat(p.counts, "/") == "3/4", "an empty table is an empty teams table")
  local r, why, probs = rules.teamPlan(doc({worms = 9}), 2)
  check(r == nil and why == "invalid" and probs[1].path == "teams.worms", "a bad member: nil, invalid, the problems")
  check(not pcall(rules.teamPlan, doc({}), 0) and not pcall(rules.teamPlan, doc({}), 5), "nTeams outside 1..4 raises")
  p = rules.teamPlan(doc({worms = 8}), 3)
  check(#p.requested == 3 and #p.counts == 3 and p.requested[1] == 8, "arrays are n long, requested keeps the pre-cap counts")
end

-- diff: kinds, keys and order (worms.1..4 then spawns), from/to
do
  local function keys(list)
    local k = {}
    for _, c in ipairs(list) do
      if c.kind == "teams" then
        k[#k + 1] = c.key .. ":" .. tostring(c.from) .. ">" .. tostring(c.to)
        check(c.path == "teams." .. c.key, "path teams.<key>")
      end
    end
    return table.concat(k, " ")
  end
  local s = keys(rules.diff(doc({worms = {4, 0, 6, 0}, spawns = "safe"})))
  check(s == "worms.1:nil>4 worms.3:nil>6 spawns:engine>safe", "teams diff: " .. s)
  s = keys(rules.diff(doc({worms = {4, 4}}), doc({worms = {0, 4, 2}, spawns = "engine"})))
  check(s == "worms.1:4>nil worms.3:nil>2 spawns:safe>engine", "a to-b diff: " .. s)
  check(#rules.diff(doc({spawns = "engine"})) == 0, "a no-op member changes nothing")
  check(select(2, rules.diff(doc({worms = 3}), doc({worms = {3, 3, 3, 3}}))) == 0, "the scalar and the array of the same counts do not differ")
  check(select(2, rules.diff(doc({worms = {0, 0}, spawns = "safe"}), doc({spawns = "safe"}))) == 0, "0 entries equal an absent worms")
end

-- Melange 0.21: the roster members and eight teams (rules_doc_selftest.cpp, teams_plan.cpp, RulesTeamPlan of release-0.21.0)
do
  local wum2, mock2 = MW.new()
  local r2 = wum2.rules
  local function ai(n, extra)
    local out = {}
    for i = 1, n do
      out[i] = {name = "M" .. i, level = 3, persona = "tactician", seed = i, worms = 4}
      for k, v in pairs(extra or {}) do out[i][k] = type(v) == "function" and v(i) or v end
    end
    return out
  end
  -- a 0.20 core knows none of them
  check(r2.validate(doc({ai = ai(1)})) == false, "0.20: teams.ai is an unknown field")
  mock2.rules.v21 = true
  local function bad(teams, path, code)
    local ok, p = r2.validate(doc(teams))
    local hit = false
    for _, x in ipairs(p or {}) do hit = hit or (x.path == path and x.code == code) end
    check(ok == false and hit, "0.21: " .. code .. " at " .. path)
  end
  local function good(teams) check(r2.validate(doc(teams)) == true, "0.21 valid: " .. dump(teams)) end
  good{ai = ai(3)}
  bad({ai = ai(4)}, "teams.ai", "too_many_teams")
  good{ai = ai(4, {side = 1}), max = 8}
  good{ai = ai(7, {side = function(i) return i % 3 + 2 end}), max = 8, sides = {{"ST:1"}}}
  bad({ai = ai(8), max = 8}, "teams.ai", "too_many_teams")
  bad({ai = ai(4), max = 8}, "teams.sides", "too_many_sides")
  bad({max = 6}, "teams.max", "enum")
  bad({sides = {{"ST:1"}, {"ST:1"}}}, "teams.sides[1][0]", "duplicate_key")
  bad({sides = {{"ST:1", 2}}}, "teams.sides[0][1]", "type")
  bad({ai = ai(1, {level = 7})}, "teams.ai[0].level", "range")
  bad({ai = ai(1, {persona = "random"})}, "teams.ai[0].persona", "enum")
  bad({ai = ai(1, {seed = 16777216})}, "teams.ai[0].seed", "range")
  good{takeover = {on = true, level = 3, afkTurns = 2}}
  local function plan(teams, n)
    local p = r2.teamPlan(teams, n)
    return p and table.concat(p.counts, "/")
  end
  local five = ai(3, {worms = 6, side = 3})
  check(plan({worms = 8, slots = 32, max = 8, ai = five}, 2) == "7/7/6/6/6", "2 x 8 + 3 x 6 in 32: 7/7/6/6/6, got " .. tostring(plan({worms = 8, slots = 32, max = 8, ai = five}, 2)))
  check(plan({worms = 8, slots = 32, max = 8, ai = ai(4, {worms = 8, side = 1})}, 4) == "4/4/4/4/4/4/4/4", "eight teams of 8: 4 each")
  local p = r2.teamPlan({ai = ai(2)}, 2)
  check(p.humans == 2 and p.ai == 2 and #p.counts == 4, "the plan says who is who")
  local np, why = r2.teamPlan({ai = ai(2)}, 3)
  check(np == nil and why == "invalid", "five teams without max 8: invalid")
  mock2.rules.noBrain = true
  bad({ai = ai(1)}, "teams.ai", "ai_unavailable")
end

H.finish("test_core_rules")
