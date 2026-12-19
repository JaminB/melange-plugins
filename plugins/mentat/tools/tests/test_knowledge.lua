local H = require("harness")
local check = H.check

local function readJson(path)
  local f = assert(io.open(path, "rb"))
  local s = f:read("a")
  f:close()
  return H.MW.jsonDecode(s)
end

-- Recorded in a real match with Kindjal 1.6.0 and Sandtide 1.1.1: {container = {field = value}}.
local RECORDED = readJson("tools/tests/fixtures/weapons_kindjal.json")
local ARSENAL = readJson("tools/tests/fixtures/arsenal.json")
local GRAVE_HINT = {roles = {"melee", "dig", "execute"}, once = {per = "team", effect = "kill", note = "kindjal.execUsed"}}
local CLONES = {
  {container = "kWeaponBazooka", clones = {{name = "kWeaponAcidSpitter", title = "Acid Spitter", mod = "kindjal", cell = 29}}},
  {container = "kWeaponGrenade", clones = {{name = "kWeaponAcidFlask", title = "Acid Flask", mod = "kindjal", cell = 39}}},
  {container = "kWeaponHolyHandGrenade",
    clones = {{name = "kWeaponCrucible", title = "Crucible", mod = "kindjal", cell = 40}}},
  {container = "kWeaponBaseballBat",
    clones = {{name = "kWeaponGraveSpade", title = "Grave Spade", mod = "kindjal", cell = 41}}},
}

-- A match with the recorded weapons. o: mods (registry rows), rows (wum.rules.weapons()), weapons, stored, testing.
local function match(o)
  local w, mock, ns = H.load(function(wum, m)
    m.registry.mods = o.mods or {}
    m.weaponRows = o.rows or {}
    m.weapons = o.weapons or RECORDED
    m.stored = {learn = o.stored}
    m.testing = o.testing
  end)
  mock.emit("melange.match.start", {})
  return w, mock, ns
end
local function kindjal(version, ai) return {id = "kindjal", version = version, enabled = true, ai = ai} end
local HINTS = {version = 1, weapons = {kWeaponGraveSpade = GRAVE_HINT, kWeaponSheep = {fire = "press-again"},
  kWeaponAcidSpitter = {poison = true}, kWeaponCrucible = {roles = {"area"}},
  kWeaponAcidFlask = {extraBursts = {{40, 0, 0}, {-40, 0, 0}}, fuse = "impact"}}}

-- every panel item of arsenal.json resolves to its family, and the fields give the census's aim class
do
  local _, _, ns = match{}
  local items, panel = ns.KNOW.build(), 0
  for _, r in ipairs(ARSENAL) do
    local k = items[r.name]
    if r.panelItem then
      panel = panel + 1
      check(k and k.family == r.family and k.id == r.id, r.name .. ": family " .. tostring(k and k.family))
      check(k and k.recipe:find("^docs/re/.+%.md$"), r.name .. " has a recipe")
      check(k and k.confidence == "calibrated" and not k.learnable, r.name .. " is a stock item")
      if k and r.class ~= "BaseWeaponContainer" then
        check(k.aim == r.aimClass, r.name .. ": aim " .. tostring(k.aim) .. ", census " .. r.aimClass)
      end
    else
      check(k == nil, r.name .. " is no item")
    end
  end
  check(panel == 39, "39 panel items")
  local banana = items.kWeaponBananaBomb.desc.damage
  check(banana.bomblets == 7 and banana.bomblet and banana.bomblet.damage.worm > 0, "bomblets are followed")
  local baz = items.kWeaponBazooka.desc
  check(baz.damage.worm == 65 and baz.damage.radius == 95 and baz.ballistics.maxPower > 0 and baz.detonate.land,
    "a descriptor holds the live values")
end

-- nothing can be read (no weapon reads yet): the family is still known
do
  local _, _, ns = match{weapons = {}}
  local k = ns.KNOW.get("kWeaponBazooka")
  check(k.family == "parabolic" and k.layer == "base" and k.aim == "parabolic", "base model without fields")
end

-- layer 2: hints first
do
  local _, mock, ns = match{mods = {kindjal("1.6.0", HINTS)}, rows = CLONES}
  mock.emit("melange.turn", {index = 1})
  local items = ns.KNOW.items
  local spade, spit, sheep = items.kWeaponGraveSpade, items.kWeaponAcidSpitter, items.kWeaponSheep
  check(spade.layer == "hint" and spade.confidence == "hinted" and spade.hint == GRAVE_HINT, "hinted clone")
  check(spade.family == "melee" and spade.share == "BaseballBat" and spade.id == 10, "a clone is its base's family and share")
  check(items.kUtilityBinoculars.taken == "kWeaponGraveSpade" and not items.kWeaponBazooka.taken, "the taken cell")
  check(spit.desc.damage.worm == 35 and spit.baseDesc.damage.worm == 65, "a clone's own numbers, and its base's")
  check(ns.KNOW.desc(spit, {derived = false}) == spit.baseDesc and ns.KNOW.desc(spit, {derived = true}) == spit.desc,
    "CPU 1 and 2 plan with the base's numbers")
  check(sheep.layer == "hint" and sheep.learnable and sheep.mod == "kindjal" and not sheep.clone, "a hinted stock item")
  check(items.kWeaponBazooka.confidence == "calibrated" and not items.kWeaponBazooka.learnable, "a re-stat stays stock")
  check(mock.logsOf("info")[1]:find("knowledge: 43 items %(38 calibrated, 5 hinted%)"), "the log line")
  check(items.kWeaponAcidFlask.family == "fuse/bounce" and items.kWeaponAcidFlask.desc.detonate.land, "impact grenade")

  -- the execution: the note says who has used it
  check(ns.KNOW.onceLeft(spade, 0) and ns.KNOW.onceLeft(spade, 1), "nobody has used it")
  mock.notes = {kindjal = {execUsed = {t0 = true}}}
  check(not ns.KNOW.onceLeft(spade, 0) and ns.KNOW.onceLeft(spade, 1), "team 0 has")
  check(not ns.KNOW.onceLeft(spit, 1), "no once effect")

  -- a match end forgets all
  mock.emit("melange.match.end", {})
  check(ns.KNOW.items == nil, "forgotten")
end

-- adapters: Kindjal before its hints
do
  local _, mock, ns = match{mods = {kindjal("1.4.1")}, rows = CLONES}
  local spade = ns.KNOW.get("kWeaponGraveSpade")
  check(spade.layer == "adapter" and spade.confidence == "adapted" and spade.hint.once, "adapter for the same major")
  mock.worms = {{slot = 4, team = 1, alive = true, health = 100}}
  mock.emit("Kindjal.Spade", {value = "d,4,100,0,0,0,0,0,0,1"})
  check(ns.KNOW.onceLeft(spade, 1), "a dig is no execution")
  mock.emit("Kindjal.Spade", {value = "x,4,0,100,270,150,520,0,0,0,0,0,0"})
  check(not ns.KNOW.onceLeft(spade, 1) and ns.KNOW.onceLeft(spade, 0), "an execution is used")
  mock.emit("Kindjal.Spade", {value = "a,4,0,120"})
  check(ns.KNOW.onceLeft(spade, 1), "an aborted one is kept")
  mock.emit("Kindjal.Spade", {value = "x,4,0,200,270,150,520,0,0,0,0,0,0"})
  mock.emit("Kindjal.Spade", {value = "c,4,0,470"})
  mock.emit("Kindjal.Spade", {value = "a,4,0,480"})
  check(not ns.KNOW.onceLeft(spade, 1), "aborted after the chop: used")
  for _, junk in ipairs{"", "x", "x,9", "a,,", "zzz"} do mock.emit("Kindjal.Spade", {value = junk}) end
  mock.emit("Kindjal.Spade", {})
  mock.emit("melange.match.start", {})
  check(ns.KNOW.onceLeft(spade, 1), "a new match, a new execution")
  check(#mock.logsOf("error") == 0, "no error: " .. table.concat(mock.logsOf("error"), "; "))
end

-- another major, or a mod that is switched off: the fields only
do
  local _, _, ns = match{mods = {kindjal("2.0.0")}, rows = CLONES}
  check(ns.KNOW.get("kWeaponGraveSpade").confidence == "derived", "no adapter for another major")
  local off = kindjal("1.6.0", HINTS)
  off.enabled = false
  _, _, ns = match{mods = {off}, rows = CLONES}
  check(ns.KNOW.get("kWeaponGraveSpade").confidence == "derived", "a switched-off mod says nothing")
  -- a clone that is declared but not live in this match
  local w = {}
  for k, v in pairs(RECORDED) do if k ~= "kWeaponCrucible" then w[k] = v end end
  _, _, ns = match{mods = {kindjal("1.6.0", HINTS)}, rows = CLONES, weapons = w}
  check(ns.KNOW.get("kWeaponCrucible") == nil, "no item for a clone that is not there")
end

-- Sandtide's messages
do
  local _, mock, ns = match{}
  local F = ns.KNOW.fact
  check(F("sandtide.line") == nil and F("nonsense") == nil, "no facts yet")
  mock.emit("Sandtide.Line", {value = "42.50|-10.00|200.00|180000|300000|1"})
  local l = F("sandtide.line")
  check(l.y == 42.5 and l.minY == -10 and l.maxY == 200 and l.phase == 1, "the line")
  mock.emit("Sandtide.Clock", {value = "v1|1|180000,0,-1,5000|140|77|180000"})   -- flags 140: team 1 empty + cursed, team 3 cursed
  local c = F("sandtide.clock")
  check(c.active == 1 and c.ms.t0 == 180000 and c.ms.t1 == 0 and c.ms.t2 == nil and c.ms.t3 == 5000, "the glasses")
  check(c.empty.t1 and c.cursed.t1 and c.cursed.t3 and not c.empty.t3 and not c.empty.t0, "the flags")
  mock.emit("Sandtide.Clock", {value = "v2|0|1,1,1,1,1,1,1,1|0|90|180000"})
  check(F("sandtide.clock").tick == 77, "another wire version is not read")
  mock.emit("Sandtide.Clock", {value = "v1|-1|1,2|0|90|180000"})
  check(F("sandtide.clock").active == nil, "no live turn")
  mock.emit("Sandtide.Curse", {value = "3,7|300|99|50,100,50|ok|0|1"})
  mock.emit("Sandtide.Break", {value = "t,1,3,150,40"})
  mock.emit("Sandtide.Curse", {value = "3,7|300|99|50,100,50|ok|0|1"})
  local u = F("sandtide.curse")
  check(u.cursed.s7 and not u.cursed.s3 and u.freed.s3, "cursed, then free")
  mock.emit("Sandtide.State", {value = "freed=3:350:600|cursed=7,12|brk=-"})
  u = F("sandtide.curse")
  check(u.cursed.s12 and u.cursed.s7 and u.freed.s3.walk == 0.35 and u.freed.s3.jump == 0.6, "the whole state")
  mock.notes = {sandtide = {line = {y = 7}}}
  check(F("sandtide.line").y == 7, "a note beats the adapter")
  check(#mock.logsOf("error") == 0, "no error: " .. table.concat(mock.logsOf("error"), "; "))
end

-- the levels' policy for clones nobody described
do
  local _, _, ns = match{mods = {kindjal("2.0.0")}, rows = CLONES}
  local K = ns.KNOW
  local spit, flask, stock = K.get("kWeaponAcidSpitter"), K.get("kWeaponAcidFlask"), K.get("kWeaponBazooka")
  local aw = function(i) return ns.LEVELS.get(i).awareness end
  for i = 1, 6 do check(K.judge(stock, aw(i), 10, 100) == 10, "a stock item always counts, level " .. i) end
  for i = 1, 2 do check(K.judge(spit, aw(i), 100, 100) == nil, "never at CPU " .. i) end
  for i = 3, 5 do
    check(K.judge(spit, aw(i), 89, 100) == nil and K.judge(spit, aw(i), 91, 100) == 91 and K.judge(flask, aw(i), 120, 100) == 120,
      "within 10 % of the best at CPU " .. i)
  end
  local walker = {clone = true, layer = "derived", aim = "walker", name = "x"}
  check(K.judge(walker, aw(5), 100, 100) == nil, "CPU 5 tries parabolic and melee clones only")
  local v, try = K.judge(spit, aw(6), 60, 100)
  check(v == 100 and try == "try", "God tries it once")
  v, try = K.judge(spit, aw(6), 160, 100)
  check(v == 100 and try == "try", "with its value capped")
  check(K.judge(spit, aw(6), 40, 100) == 40, "not when it is far off")
  K.markTried("kWeaponAcidSpitter")
  v, try = K.judge(spit, aw(6), 160, 100)
  check(v == 160 and not try, "then it counts as it is")
  local hinted = {clone = true, layer = "hint", aim = "walker", hint = {}, name = "y"}
  check(K.judge(hinted, aw(1), 5, 100) == 5, "a hinted clone counts at CPU 1")
end

-- an aim class nobody can operate
do
  local w = {}
  for k, v in pairs(RECORDED) do w[k] = v end
  w.kWeaponAcidSpitter = setmetatable({IsPoweredWeapon = false}, {__index = RECORDED.kWeaponAcidSpitter})
  local _, _, ns = match{mods = {kindjal("1.6.0", HINTS)}, rows = CLONES, weapons = w}
  local k = ns.KNOW.get("kWeaponAcidSpitter")
  check(k.layer == "unknown" and k.confidence == "none" and not k.learnable, "unknown kind")
  for i = 1, 6 do check(ns.KNOW.judge(k, ns.LEVELS.get(i).awareness, 1000, 1) == nil, "never chosen") end
  local rows = {{container = "kWeaponFromElsewhere", clones = {{name = "kWeaponAcidFlask", mod = "kindjal", cell = 39}}}}
  _, _, ns = match{mods = {kindjal("1.6.0", HINTS)}, rows = rows}
  check(ns.KNOW.get("kWeaponAcidFlask").layer == "unknown", "a clone of nothing we know")
end

-- ---------------------------------------------------------------- learning
local function near(a, b) return math.abs(a - b) < 1e-6 end

do
  local w, mock, ns = match{mods = {kindjal("1.6.0", HINTS)}, rows = CLONES}
  local L, K = ns.LEARN, ns.KNOW
  local spit, baz = K.get("kWeaponAcidSpitter"), K.get("kWeaponBazooka")
  for _ = 1, 20 do
    local v, why = L.sample(baz, 100, 10)
    check(v == nil and why == "stock", "a stock item is not learned")
  end
  check(L.multiplier(baz) == 1 and mock.stored.learn == nil, "the Bazooka's value is unchanged")
  check(L.sample(spit, 3, 100) == nil, "too small to tell")
  L.sample(spit, 100, 50)
  L.sample(spit, 100, 50)
  check(L.multiplier(spit) == 1, "two samples are not enough")
  L.sample(spit, 100, 50)
  local m = L.multiplier(spit)
  check(near(m, 1 - 0.5 * (1 - 0.75 ^ 3)), "three are: " .. m)
  check(mock.stored.learn["kWeaponAcidSpitter@kindjal@1.6.0"].n == 3, "stored by weapon@mod@version")
  for _ = 1, 60 do L.sample(spit, 100, 0) end
  check(L.multiplier(spit) >= 0.5 and L.multiplier(spit) < 0.51, "0.5 at least")
  for _ = 1, 60 do L.sample(spit, 10, 900) end
  check(L.multiplier(spit) <= 1.5 and L.multiplier(spit) > 1.49, "1.5 at most")
  for _ = 1, 3 do L.sampleRadius(spit, 45, 90) end
  check(L.radius(spit) > 1 and L.radius(baz) == 1, "the radius too")
  local stored = mock.stored.learn

  -- a restart keeps it, a new version does not
  _, mock, ns = match{mods = {kindjal("1.6.0", HINTS)}, rows = CLONES, stored = stored}
  check(near(ns.LEARN.multiplier(ns.KNOW.get("kWeaponAcidSpitter")), L.multiplier(spit)), "kept over a restart")
  _, mock, ns = match{mods = {kindjal("1.6.1", HINTS)}, rows = CLONES, stored = stored}
  check(ns.LEARN.multiplier(ns.KNOW.get("kWeaponAcidSpitter")) == 1 and next(mock.stored.learn) == nil, "reset by a version")
  -- another mod's clone of the same name keeps its own
  _, mock, ns = match{mods = {}, rows = {}, stored = {["kWeaponAcidSpitter@kindjal@1.6.0"] = {n = 5, m = 0.7, rn = 0, r = 1}}}
  ns.KNOW.build()
  check(mock.stored.learn["kWeaponAcidSpitter@kindjal@1.6.0"], "kept while the plugin is off")
  -- junk in the store
  _, mock, ns = match{mods = {kindjal("1.6.0", HINTS)}, rows = CLONES, stored = {["kWeaponAcidSpitter@kindjal@1.6.0"] = "x", y = 1}}
  check(ns.LEARN.multiplier(ns.KNOW.get("kWeaponAcidSpitter")) == 1, "junk is ignored")
end

-- the damage of a blast
do
  local _, _, ns = match{}
  local B = ns.LEARN.blast
  check(B(50, 100, 0) == 50 and B(50, 100, 10) == 50 and B(50, 100, 26) == 50, "full close by")
  check(near(B(50, 100, 60), 30) and B(50, 100, 109.9) == 1 and B(50, 100, 110) == 0, "then linear")
  check(B(nil, 100, 0) == 0 and B(50, nil, 0) == 0, "no numbers, no damage")
end

-- a watched shot, from the press to the next turn
local function worm(slot, x, hp, o)
  local w = {slot = slot, team = slot % 2, alive = true, health = hp, pos = {x = x, y = 0, z = 0}, weapon = 1}
  for k, v in pairs(o or {}) do w[k] = v end
  return w
end
local function play(mock, turn, by, events, after, pointBlank)
  mock.turn = {index = turn, worm = by}
  mock.emit("melange.turn", {index = turn})
  if not pointBlank then mock.emit("Weapon.Fired", {}) end
  for _, e in ipairs(events) do mock.emit(e[1], e[2]) end
  if pointBlank then mock.emit("Weapon.Fired", {}) end
  if after then after() end
  mock.turn = {index = turn + 1}
  mock.emit("melange.turn", {index = turn + 1})
end
local function boom(x, r) return {"Explosion", {damageEpicentre = {x, 0, 0}, wormDamageRadius = r, wormDamage = 1}} end

do
  local _, mock, ns = match{mods = {kindjal("1.6.0", HINTS)}, rows = CLONES}
  ns.KNOW.build()
  local spit = ns.KNOW.get("kWeaponAcidSpitter")
  local function reset(clone)
    mock.worms = {worm(0, 500, 100, {clone = clone}), worm(1, 0, 100), worm(2, 5, 100, {poisoned = true})}
  end
  for t = 1, 4 do
    reset("kWeaponAcidSpitter")
    play(mock, t, 0, {boom(0, 70), {"Land.NewShape", {radius = 45}}, {"Worm.Damaged", {}}},
      function() mock.worms[2].health = 82.5; mock.worms[3].health = 40 end)   -- 17.5 of the 35 predicted; poison is left out
  end
  local st = ns.LEARN.stats.kWeaponAcidSpitter
  check(st.shots == 4 and st.samples == 4 and st.predicted == 35 and st.observed == 17.5 and st.hurt, "four samples")
  check(near(ns.LEARN.multiplier(spit), 0.5 + 0.5 * 0.75 ^ 4), "halved: " .. ns.LEARN.multiplier(spit))
  check(ns.LEARN.radius(spit) == 1, "the crater was as promised")

  -- 20 Bazooka shots that do far less than predicted
  for t = 10, 29 do
    reset(nil)
    play(mock, t, 0, {boom(0, 95)}, function() mock.worms[2].health = 99 end)
  end
  st = ns.LEARN.stats.kWeaponBazooka
  check(st.shots == 20 and st.samples == 0 and st.why == "stock" and st.predicted == 65, "seen, not learned")
  check(ns.LEARN.multiplier(ns.KNOW.get("kWeaponBazooka")) == 1, "the Bazooka's value is unchanged")

  -- the Flask's side bursts are in its prediction
  reset("kWeaponAcidFlask")
  mock.worms[1].weapon = 2
  play(mock, 40, 0, {boom(0, 60), boom(40, 60), boom(-40, 60)}, function() mock.worms[2].health = 50 end)
  st = ns.LEARN.stats.kWeaponAcidFlask
  check(near(st.predicted, 25 + 2 * 25 * 0.6), "three bursts predicted: " .. tostring(st.predicted))

  -- a point-blank shell bursts before Weapon.Fired is sent; a blast in a turn without a shot says nothing
  local n = ns.LEARN.stats.kWeaponAcidSpitter.samples
  reset("kWeaponAcidSpitter")
  play(mock, 45, 0, {boom(0, 70)}, function() mock.worms[2].health = 65 end, true)
  check(ns.LEARN.stats.kWeaponAcidSpitter.samples == n + 1, "a point-blank shot counts")
  reset("kWeaponAcidSpitter")
  mock.turn = {index = 47, worm = 0}
  mock.emit("melange.turn", {index = 47})
  mock.emit(table.unpack(boom(0, 70)))
  mock.emit("melange.turn", {index = 48})
  check(ns.LEARN.stats.kWeaponAcidSpitter.samples == n + 1, "no shot, no sample")

  -- a drowned worm, a miss, two weapons in a turn and a shell into nothing say nothing
  local before = ns.LEARN.multiplier(spit)
  reset("kWeaponAcidSpitter")
  play(mock, 50, 0, {boom(0, 70)}, function() mock.worms[2].alive = false end)
  reset("kWeaponAcidSpitter")
  play(mock, 52, 0, {boom(4000, 70)})
  reset("kWeaponAcidSpitter")
  play(mock, 54, 0, {})
  reset("kWeaponAcidSpitter")
  play(mock, 56, 0, {boom(0, 70)}, function()
    mock.worms[1].clone, mock.worms[1].weapon = nil, 2
    mock.emit("Weapon.Fired", {})
  end)
  check(ns.LEARN.stats.kWeaponAcidSpitter.why == "mixed" and ns.LEARN.multiplier(spit) == before, "no samples")

  -- a melee hit counts by who lost health, a miss does not
  for t = 60, 63 do
    reset("kWeaponGraveSpade")
    mock.worms[1].weapon = 10
    play(mock, t, 0, {}, function() mock.worms[2].health = t == 63 and 100 or 85 end)
  end
  st = ns.LEARN.stats.kWeaponGraveSpade
  check(st.shots == 4 and st.samples == 3 and ns.LEARN.multiplier(ns.KNOW.get("kWeaponGraveSpade")) > 1, "three hits, one miss")

  -- the attract demo teaches nothing
  mock.ui = {attract = true}
  reset("kWeaponAcidSpitter")
  local shots = ns.LEARN.stats.kWeaponAcidSpitter.shots
  play(mock, 70, 0, {boom(0, 70)})
  check(ns.LEARN.stats.kWeaponAcidSpitter.shots == shots, "not from the demo")
  check(#mock.logsOf("error") == 0 and #mock.faults == 0, "no error: " .. table.concat(mock.logsOf("error"), "; "))
end

-- the test switches count in a test run only
do
  local stored = {["kWeaponAcidSpitter@kindjal@1.6.0"] = {n = 5, m = 0.7, rn = 0, r = 1}}
  local _, mock, ns = match{mods = {kindjal("1.6.0", HINTS)}, rows = CLONES, stored = stored}
  local T = mock.env.MENTAT_TEST
  check(T.learning{off = true, reset = true} == false and T.knowledge() == nil and T.learned() == nil, "no test run")
  mock.emit("melange.match.start", {})
  check(near(ns.LEARN.multiplier(ns.KNOW.get("kWeaponAcidSpitter")), 0.7), "learning goes on")

  _, mock, ns = match{mods = {kindjal("1.6.0", HINTS)}, rows = CLONES, stored = stored, testing = true}
  T = mock.env.MENTAT_TEST
  check(T.learning{off = true} == true, "a test run")
  local spit = ns.KNOW.get("kWeaponAcidSpitter")
  check(ns.LEARN.multiplier(spit) == 1 and select(2, ns.LEARN.sample(spit, 50, 10)) == "off", "learning off")
  check(mock.stored.learn["kWeaponAcidSpitter@kindjal@1.6.0"].n == 5, "the store is kept")
  T.learning{off = true, reset = true}
  mock.emit("melange.match.start", {})
  check(next(mock.stored.learn) == nil, "the store is reset at the match start")
  check(mock.logsOf("info")[1]:find("learning (test): off, store reset", 1, true), "and logged")
  check(#T.knowledge() == 43 and T.learned().store, "the dump")
end

H.finish("knowledge")
