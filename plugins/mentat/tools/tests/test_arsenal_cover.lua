-- O11, static part: every level's candidate generator covers every panel item of docs/re/arsenal.json (the fixture), 0 exclusions.
-- For each level and each panel item: a model plays it (FAMILY), it is not hidden by the knowledge layer, the search lists it
-- (PLAN.items, with the item held), its prior is above 0 (calibration may lower a weight, never to 0), and the level's
-- awareness lets a stock item's value count (KNOW.judge). The panel list is read from the fixture, so a new item fails here.
local H = require("harness")
local PW = require("plan_world")
local ns = PW.plugin()
local check = H.check
local LEVELS, FAMILY, KNOW, PLAN = ns.LEVELS, ns.FAMILY, ns.KNOW, ns.PLAN

local f = assert(io.open("tools/tests/fixtures/arsenal.json", "rb"))
local ARSENAL = H.MW.jsonDecode(f:read("a"))
f:close()

local panel = {}
for _, r in ipairs(ARSENAL) do
  if r.panelItem then panel[#panel + 1] = r.name end
end
check(#panel == 39, "39 panel items in the census (got " .. #panel .. ")")
check(#FAMILY.unregistered() == 0, "no panel item without a model: " .. table.concat(FAMILY.unregistered(), ","))

local all = setmetatable({}, {__index = function() return -1 end})   -- every item held, unlimited
local excluded = 0
for level = 1, 6 do
  local lv = LEVELS.get(level)
  local w = PW.world(level)
  w.ammo = all
  local listed = {}
  for _, it in ipairs(PLAN.items(w, {level = level, persona = "neutral", seed = 1})) do listed[it.name] = it end
  for _, name in ipairs(panel) do
    local k = KNOW.items[name]
    local tag = "level " .. level .. " " .. name
    local ok = k ~= nil and k.layer ~= "unknown" and FAMILY.of(k) ~= nil and listed[name] ~= nil
    local prior = k and (lv.prior.item[k.share] or 1) * (lv.prior.family[k.family] or 1) or 0
    if prior <= 0 then ok = false end
    if ok and KNOW.judge(k, lv.awareness, 10, 10) == nil then ok = false end
    if ok and not (listed[name].worth > 0) then ok = false end
    if not ok then excluded = excluded + 1 end
    check(ok, tag .. " is a candidate")
    -- forced, as the matrix does it: the search offers it alone
    local only = PLAN.items(w, {level = level, persona = "neutral", seed = 1, force = {weapon = name}})
    check(#only == 1 and only[1].name == name, tag .. " alone when forced")
  end
end
check(excluded == 0, excluded .. " exclusions")
H.finish("arsenal cover")
