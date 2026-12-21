local H = require("harness")
local _, _, ns = H.load()
local P = ns.PERSONAS
local spice = H.MW.spice()

local want = {"sardaukar", "tactician", "fremen", "reaver", "bene-gesserit", "swordmaster", "smuggler", "navigator",
  "companion", "random", "neutral"}
local personas = spice.aiCatalog.personas
H.check(#personas == #want, "11 personas")
local banks, seen = {}, {}
for i, id in ipairs(want) do
  local p = personas[i]
  H.check(p.id == id, "persona " .. i .. " is " .. id)
  -- companion is offered by name: Landsraad 1.3 adds it as a "Phone player" and leaves it out of Random
  H.check((p.hidden == true) == (id == "neutral"), id .. ": only neutral is hidden")
  if P.PLAIN[id] then
    H.check(P.style(id) == nil and p.names == nil and p.speech == nil, id .. " is plain")
  else
    H.check(P.style(id) ~= nil, id .. " has a style")
    H.check(p.speech and not banks[p.speech], id .. " has a voice of its own")
    banks[p.speech or ""] = true
    H.check(p.cosmetics ~= nil, id .. " has a look")
    H.check(#p.names.teams >= 8 and #p.names.worms >= 16, id .. ": enough names")
    for _, kind in ipairs{"teams", "worms"} do
      for _, n in ipairs(p.names[kind]) do
        H.check(#n >= 2 and #n <= 20 and n:find("^[A-Za-z][A-Za-z ]*$"), id .. ": the name " .. n)
        H.check(not seen[kind .. n], "two personas share " .. n)
        seen[kind .. n] = true
      end
    end
  end
end

-- the styles the benches look for
local s = P.data
H.check(s.swordmaster.melee >= 0.8 and s.sardaukar.melee >= 0.8 and s.tactician.melee <= 0.3, "melee")
H.check(s.smuggler.greed >= 0.8 and s.navigator.greed <= 0.2 and s.smuggler.novelty >= 0.8, "greed and novelty")

-- bad styles are refused
local function bad(what, data) H.check(not P.load(data) and P.data == s, what) end
local function with(k, v)
  local t = {}
  for a, x in pairs(s.reaver) do t[a] = x end
  t[k] = v
  return t
end
bad("out of range", {reaver = with("melee", 1.1)})
bad("unknown axis", {reaver = with("charm", 0.5)})
bad("missing axis", {reaver = {melee = 1}})
bad("a style for a plain persona", {neutral = with("melee", 0.5)})
bad("not a table", 3)

H.finish("personas")
