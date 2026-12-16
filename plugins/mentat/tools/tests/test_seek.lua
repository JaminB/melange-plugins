-- SEEK (73_seek.lua) on the recorded worlds: what becomes of a phone's attack orders. The kinds of turn that came to nothing in
-- the first real match are here as orders: a blow out of reach, a shot with land in the way, an enemy nothing can reach from
-- where the worm stands. Frames are 50 ms (20 a second, as that match ran), 5 slices each, as in THINK.
local H = require("harness")
local PW = require("plan_world")
local check = H.check
local ns = PW.plugin()
local SEEK, PLAN = ns.SEEK, ns.PLAN

local most = 0
-- Runs fn with a clock that goes on by the frame. Returns its result and the ms it took.
local function run(w, fn)
  local n, t0 = 0, 100000
  w.now = function() return t0 + n // 5 * 50 end
  local r = PW.run(fn, function(co)
    n = n + 1
    local k = 0
    debug.sethook(co, function() if not PW.inLand then k = k + 1000 end most = math.max(most, k) end, "", 1000)
  end)
  return r, n // 5 * 50
end
local ARMS = {kWeaponBazooka = -1, kWeaponGrenade = -1, kWeaponShotgun = -1, kWeaponFirePunch = -1, kWeaponBaseballBat = 2, kWeaponDynamite = 2,
  kWeaponSheep = 2, kWeaponProd = -1}
local function world(i)
  return PW.world(i, nil, function(s)
    s.ammo = {}
    for k, v in pairs(ARMS) do s.ammo[k] = v end
  end)
end
local function find(i, o, edit)
  local w = world(i)
  if edit then edit(w) end
  o.level = o.level or 6
  o.budget, o.maxMs, o.persona, o.seed = o.budget or ns.REMOTE.walkLimit(o.level), o.maxMs or 12000, "companion", 1
  o.till, o.note = 100000 + (o.ms or 6000), {}
  local s, ms = run(w, function() return SEEK.find(w, o) end)
  return s, ms, w
end
-- Plays what was found, as EXEC does: from the place it names, the shot is searched again.
local function played(i, o, s)
  local w = world(i)
  if s.stance then w.me.pos = {x = s.stance.pos.x, y = s.stance.pos.y, z = s.stance.pos.z} end
  local p = run(w, function()
    return PLAN.decide(w, {level = o.level, persona = "companion", seed = 1, places = PLAN.here,
      force = {weapon = s.item, target = s.slot, stance = "here", order = true, kind = true}})
  end)
  return p, w
end
local function strikes(p, slot)
  for _, r in ipairs(p.rows or {}) do
    if r.slot == slot and (r.damage + (r.fall or 0) > 0.5 or r.drown > 0.05) then return true end
  end
  return false
end
local function hurtsOwn(w, p)
  local side = {}
  for _, x in ipairs(w.worms) do side[x.slot] = x.side end
  for _, r in ipairs(p.rows or {}) do
    if side[r.slot] == w.side and r.damage + (r.fall or 0) > 0.5 then return true end
  end
  return false
end

local orders, steps, from, walks, won, slowest, long = 0, {order = 0, weapon = 0, target = 0}, 0, 0, 0, 0, 0
local items = {"kWeaponFirePunch", "kWeaponBazooka", "kWeaponShotgun", "kWeaponSheep", "kWeaponDynamite", "kWeaponGrenade"}
for i = 1, #PW.snaps, 2 do
  local w = world(i)
  local e = w.enemies[1 + i % #w.enemies]
  local item = items[1 + (i // 2) % #items]
  for _, level in ipairs{6, 2} do
    local o = {weapon = item, target = e.slot, level = level}
    local s, ms, sw = find(i, o)
    orders, slowest = orders + 1, math.max(slowest, ms)
    if s then
      steps[s.step] = steps[s.step] + 1
      if not s.stance then from = from + 1 else
        walks = walks + 1
        long = math.max(long, s.stance.dist)
        check(s.stance.dist <= ns.REMOTE.walkLimit(level), "world " .. i .. ": inside the level's walk")
        for _, k in ipairs(s.stance.kinds) do
          check(k ~= "jump" or ns.LEVELS.get(level).movement.jump, "world " .. i .. ": no hop the level has not")
        end
      end
      check(s.step ~= "order" or s.item == item and s.slot == e.slot, "the order as it was given")
      check(s.step ~= "weapon" or s.slot == e.slot, "another weapon at the same enemy")
      local p, pw = played(i, o, s)
      if p.kind == "attack" then
        won = won + 1
        check(strikes(p, s.slot), "world " .. i .. ": it hits the one it is for: " .. PLAN.text(p))
        check(not hurtsOwn(pw, p), "world " .. i .. ": hurts its own: " .. PLAN.text(p))
      end
    end
  end
end
local got = steps.order + steps.weapon + steps.target
print(string.format("orders: %d on %d worlds, %d with a shot (%d as ordered, %d another weapon, %d another enemy; %d from here, %d after a walk of up to %.0f), %d played; slowest %d ms, %d instructions a slice",
  orders, (#PW.snaps + 1) // 2, got, steps.order, steps.weapon, steps.target, from, walks, long, won, slowest, most))
check(got == orders and won == got, "every order on these maps ends in a shot: " .. got .. ", " .. won .. " played, of " .. orders)
check(steps.order >= 18 and walks >= 8, "and it walks for the player's own choice")

-- a blow at an enemy out of reach: the worm goes up beside it (world 37), and no further than it must
do
  local o = {weapon = "kWeaponFirePunch", target = nil, level = 6}
  local w = world(37)
  local e = w.enemies[1 + 37 % #w.enemies]
  o.target = e.slot
  local s = find(37, o)
  check(s and s.step == "order" and s.stance and s.stance.spot, "a blow: walks up beside it")
  local d = math.sqrt((s.stance.spot.x - e.pos.x) ^ 2 + (s.stance.spot.z - e.pos.z) ^ 2)
  check(d > 10 and d < 25, "beside it: " .. d)
  check(find(37, {weapon = "kWeaponFirePunch", target = e.slot, budget = 0}).step ~= "order", "with no walk left, something else")
  local key = SEEK.key("kWeaponFirePunch", e.slot)
  local again = find(37, {weapon = "kWeaponFirePunch", target = e.slot, worse = {[key .. "/" .. s.stance.id] = true}})
  check(again and not (again.stance and again.stance.id == s.stance.id and again.item == s.item), "a place that failed is not offered again")
end

-- what the search while the player plans finds is what the turn uses, at once; a level it asks too much of looks for itself
do
  local pairs_, here, reach, none, slowest, worst = 0, 0, 0, 0, 0, 0
  for _, i in ipairs{5, 17, 29, 37, 45} do
    local w = PW.world(i)
    for k, v in pairs(ARMS) do w.ammo[k] = v end
    local store, told = SEEK.store(w.me.pos), 0
    local o = {level = 6, persona = "companion", seed = 1}
    local _, ms = run(w, function()
      PLAN.options(w, o, function(name, slot, how, own)
        store.here[SEEK.key(name, slot)], store.own[SEEK.key(name, slot)] = how, own or nil
      end)
      return SEEK.scout(w, o, store, function() told = told + 1 end)
    end)
    slowest, worst = math.max(slowest, ms), math.max(worst, store.work)
    check(told >= 1 and told <= 8 and store.done, "world " .. i .. ": told now and then, and at the end: " .. told)
    local one
    for key, how in pairs(store.here) do
      pairs_ = pairs_ + 1
      local s = store.walk[key]
      if how then here = here + 1 elseif s then
        reach = reach + 1
        if s.level == 1 and (not one or key < one) then one = key end
        check(s.stance.dist <= ns.REMOTE.walkLimit(s.level), "inside the walk of the level it names")
      else none = none + 1 end
    end
    if one then
      local item, slot = one:match("^(.*)@(%d+)$")
      local w2 = PW.world(i)
      for k, v in pairs(ARMS) do w2.ammo[k] = v end
      w2.me.pos = {x = store.pos.x, y = store.pos.y, z = store.pos.z}
      local s, took = run(w2, function()
        return SEEK.find(w2, {weapon = item, target = math.tointeger(tonumber(slot)), level = 1, budget = 250, maxMs = 60000, till = 106000, store = store,
          persona = "companion", seed = 1})
      end)
      check(s and s.step == "order" and s.stance == store.walk[one].stance and took <= 100, "world " .. i .. ": the turn has it ready: " .. took)
    end
  end
  print(string.format("scouted: %d pairs on 5 worlds, %d from here, %d after a walk, %d not at all; slowest %d ms, %.0f work", pairs_, here, reach, none,
    slowest, worst))
  check(reach > 0 and none > 0, "both kinds are there")
  check(slowest <= 30000, "done while the player still thinks: " .. slowest)
end

-- "No shot from anywhere" is only said when every place was tried: held against a gun's shot from every fourth node of the reach.
do
  local function only(i, item) return PW.world(i, nil, function(s) s.ammo = {[item] = -1} end) end
  local function scouted(i, item)
    local w = only(i, item)
    local store = SEEK.store(w.me.pos)
    local o = {level = 6, persona = "companion", seed = 1}
    local _, ms = run(w, function()
      PLAN.options(w, o, function(name, slot, how, own, cut)
        local key = SEEK.key(name, slot)
        store.here[key], store.own[key] = how, own or nil
        if store.cut then store.cut[key] = cut or nil end
      end)
      return SEEK.scout(w, o, store)
    end)
    return store, ms, w
  end
  local can, found, wrong, none, unknown = 0, 0, 0, 0, 0
  for _, i in ipairs{5, 13, 33, 49} do
    local store = scouted(i, "kWeaponShotgun")
    local w = only(i, "kWeaponShotgun")
    run(w, function()
      local ctx, _, try, its = PLAN.prober(w, {level = 6, persona = "companion", seed = 1})
      local R = ns.MOVE.ways(w, {level = 6, budget = 1000, maxMs = 40000})
      for _, e in ipairs(ctx.nearest) do
        local key = SEEK.key("kWeaponShotgun", e.slot)
        if store.here[key] == false then
          local shot = false
          for k = 2, #R.order, 4 do
            w.limit = math.huge
            shot = shot or try(ns.MOVE.stanceOf(w, R, R.order[k]), its[1], e.slot) ~= nil
            if shot then break end
          end
          if shot then can = can + 1 end
          if shot and store.walk[key] then found = found + 1 end
          if shot and store.walk[key] == false then wrong = wrong + 1 end
          if store.walk[key] == false then none = none + 1 end
        end
      end
    end)
  end
  print(string.format("shotgun: %d targets with a shot after a walk, %d found, %d called impossible; %d called impossible in all", can, found, wrong, none))
  check(wrong == 0, "no shot that there is is called impossible: " .. wrong)
  check(found == can and can > 10 and none > 0, "and each is found: " .. found .. " of " .. can)
  local store, _, w = scouted(45, "kWeaponSheep")
  for _, e in ipairs(w.enemies) do
    local key = SEEK.key("kWeaponSheep", e.slot)
    check(store.walk[key] ~= false, "a throw is tried from some places only: not known, not impossible")
    if store.here[key] == false and not store.walk[key] then unknown = unknown + 1 end
  end
  check(store.done and unknown > 0, "the search is over, and says so")
end

-- A sentry gun shoots far: "none" for it is held against every third node too, a blow's against every one.
-- Two guns with another blast do not share their places.
do
  local function scouted(i, ammo)
    local w = PW.world(i, nil, function(s) s.ammo = {} for _, k in ipairs(ammo) do s.ammo[k] = -1 end end)
    local store, o = SEEK.store(w.me.pos), {level = 6, persona = "companion", seed = 1}
    PW.run(function()
      PLAN.options(w, o, function(name, slot, how, own, cut)
        local key = SEEK.key(name, slot)
        store.here[key], store.cut[key] = how, cut or nil
      end)
      SEEK.scout(w, o, store)
    end)
    return store
  end
  local function wrong(item, worlds, step)
    local none, bad = 0, 0
    for _, i in ipairs(worlds) do
      local store = scouted(i, {item})
      local w = PW.world(i, nil, function(s) s.ammo = {[item] = -1} end)
      PW.run(function()
        local ctx, _, try, its = PLAN.prober(w, {level = 6, persona = "companion", seed = 1})
        local R = ns.MOVE.ways(w, {level = 6, budget = 1000, maxMs = 40000})
        for _, e in ipairs(ctx.nearest) do
          if store.walk[SEEK.key(item, e.slot)] == false then
            none = none + 1
            for k = 2, R and #R.order or 0, step do
              w.limit = math.huge
              if try(ns.MOVE.stanceOf(w, R, R.order[k]), its[1], e.slot) then bad = bad + 1 break end
            end
          end
        end
      end)
    end
    return bad, none
  end
  local bad, none = wrong("kWeaponSentryGun", {1, 13, 45, 49}, 3)
  local bad2, none2 = wrong("kWeaponFirePunch", {5, 37, 49}, 1)
  print(string.format("impossible: a sentry gun at %d enemies, %d of them wrong; a Fire Punch at %d, %d wrong", none, bad, none2, bad2))
  check(bad == 0 and none > 0, "a sentry gun's none is none: " .. bad .. " wrong of " .. none)
  check(bad2 == 0 and none2 > 0, "a blow's none is none: " .. bad2 .. " wrong of " .. none2)

  local weapon = ns.PHYS.weapon
  function ns.PHYS.weapon(name, hint)      -- a mod's gun: the Shotgun with a bigger blast
    if name ~= "kWeaponSniperRifle" then return weapon(name, hint) end
    local W = {}
    for k, v in pairs(weapon("kWeaponShotgun")) do W[k] = v end
    W.name, W.damageRadius = name, 90
    return W
  end
  local lost, more = 0, 0
  for _, i in ipairs{1, 9, 33, 45, 49} do
    local alone, both = scouted(i, {"kWeaponSniperRifle"}), scouted(i, {"kWeaponShotgun", "kWeaponSniperRifle"})
    for key, how in pairs(alone.here) do
      if how == false and alone.walk[key] then
        if not both.walk[key] then lost = lost + 1 end
        if both.walk[key:gsub("SniperRifle", "Shotgun")] == false then more = more + 1 end
      end
    end
  end
  ns.PHYS.weapon = weapon
  print(string.format("two guns: %d shots only the bigger blast has, %d lost beside the other gun", more, lost))
  check(lost == 0 and more > 0, "a gun's places are its own: " .. lost .. " lost, " .. more .. " only its own")
end

-- A plugin has 16 MB in all, and a big map's graph takes a good part of it: the search adds little, with the whole arsenal too.
do
  local function kb() collectgarbage() collectgarbage() return collectgarbage("count") end
  local w = PW.world(5, nil, function(s) for k in pairs(s.ammo) do s.ammo[k] = -1 end end)
  local store, o = SEEK.store(w.me.pos), {level = 6, persona = "companion", seed = 1}
  local base, top, n = kb(), 0, 0
  PW.run(function()
    PLAN.options(w, o, function(name, slot, how) store.here[SEEK.key(name, slot)] = how end)
    SEEK.scout(w, o, store)
  end, function()
    n = n + 1
    if n % 40 == 0 then top = math.max(top, kb() - base) end
  end)
  print(string.format("memory: the search holds %.0f KB at most, on a map of %d nodes", top, #w.nav.nodes))
  check(top < 5000, "a search is light on memory: " .. top)
end

-- what poisons or stands guard counts as hitting; and poison counts as harm to the worm's own side
do
  local function listed(i, item, friend)
    local w = PW.world(i, nil, function(s) s.ammo = {[item] = -1} end)
    local e = w.enemies[1]
    if friend then
      for _, x in ipairs(w.worms) do
        if x.side == w.side and x.slot ~= w.me.slot then x.pos = {x = e.pos.x + 12, y = e.pos.y, z = e.pos.z} break end
      end
    end
    local list = run(w, function() return PLAN.options(w, {level = 6, persona = "companion", seed = 1}) end)
    return #list[1].here, w, e
  end
  local function ordered(i, item, slot, edit)
    local w = PW.world(i, nil, function(s) s.ammo = {[item] = -1} end)
    if edit then edit(w) end
    return run(w, function()
      return PLAN.decide(w, {level = 6, persona = "companion", seed = 1, work = 4000, places = PLAN.here,
        force = {weapon = item, target = slot, stance = "here", order = true, kind = true}})
    end), w
  end
  local sentry, gas, shots = 0, 0, 0
  for _, i in ipairs{5, 17, 29, 37, 45} do
    local n, w = listed(i, "kWeaponSentryGun")
    sentry, gas = sentry + n, gas + listed(i, "kWeaponGasCanister")
    for _, e in ipairs(w.enemies) do
      local p = ordered(i, "kWeaponSentryGun", e.slot)
      if p.kind == "attack" then
        shots = shots + 1
        check(p.target.slot == e.slot, "a sentry gun for the enemy it was ordered at")
      end
    end
  end
  print(string.format("a sentry gun can be ordered at %d enemies, a gas canister at %d; %d sentry orders played", sentry, gas, shots))
  check(sentry > 0 and gas > 0 and shots > 0, "both are weapons a player can order")
  local arrows = 0
  for _, i in ipairs{5, 17, 29, 37, 45, 39, 51} do
    for k = 1, 3 do
      local e = PW.world(i).enemies[k]
      local mate
      local p = e and ordered(i, "kWeaponPoisonArrow", e.slot, function(w)
        for _, x in ipairs(w.worms) do
          if not mate and x.side == w.side and x.slot ~= w.me.slot then mate = x x.pos = {x = e.pos.x + 12, y = e.pos.y, z = e.pos.z} end
        end
      end)
      if mate and p.kind == "attack" then
        arrows = arrows + 1
        for _, r in ipairs(p.rows) do check(r.slot ~= mate.slot or not r.poison, "world " .. i .. ": poisons its friend") end
      end
    end
  end
  check(arrows > 0, "some arrows can still be shot")
end

-- its own worms: an enemy with a friend right beside it is not blown up with it
do
  local tried, kept = 0, 0
  for _, i in ipairs{29, 39, 51} do
    local w0 = world(i)
    local e = w0.enemies[1 + i % #w0.enemies]
    local function friend(w)
      for _, x in ipairs(w.worms) do
        if x.side == w.side and x.slot ~= w.me.slot then x.pos = {x = e.pos.x + 12, y = e.pos.y, z = e.pos.z} return true end
      end
    end
    if friend(w0) then
      local s = find(i, {weapon = "kWeaponBazooka", target = e.slot}, friend)
      tried = tried + 1
      if s then
        local w = world(i)
        friend(w)
        if s.stance then w.me.pos = {x = s.stance.pos.x, y = s.stance.pos.y, z = s.stance.pos.z} end
        local p = run(w, function() return PLAN.decide(w, {level = 6, persona = "companion", seed = 1, places = PLAN.here,
          force = {weapon = s.item, target = s.slot, stance = "here", order = true, kind = true}}) end)
        check(p.kind ~= "attack" or not hurtsOwn(w, p), "world " .. i .. ": the friend is left alone: " .. PLAN.text(p))
        if s.step ~= "order" then kept = kept + 1 end
      end
    end
  end
  check(tried > 0, "there were friends to spare")
end

-- no time: it stops at its limit, says so, and an order still gets what can be found at once
do
  local s, ms = find(45, {weapon = "kWeaponDynamite", target = world(45).enemies[1 + 45 % #world(45).enemies].slot, ms = 600})
  check(ms <= 900, "stops when its time is up: " .. ms)
  local gone = find(45, {weapon = "kWeaponBazooka", target = nil})
  check(gone and gone.step == "target", "no enemy named (it is gone): the nearest that can be hit")
end
check(most < 250000, "a slice is well inside a call's 500000 instructions: " .. most)
H.finish("seek")
