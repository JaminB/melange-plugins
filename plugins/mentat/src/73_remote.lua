-- REMOTE: the game's side of the phone controller (Melange docs/phone-protocol.md, sections 5 and 6). A roster team of the
-- persona `companion` is played from a phone: its turn waits for an order (where to go, what to fire, at whom; or a move only,
-- which fires nothing; an attack may also name where to hide after the shot) and an answer
-- (the level, 1 to 6, that governs how far it walks and how well it shoots; or 0, "below zero", for a chess move that threw
-- the game away: the worm then walks nowhere and fires at its own feet). EXEC plays the turn.
--
-- Several teams of this machine may each be played from a phone of their own (section 15 there): results, and orders for a turn
-- to come, are kept per team, and none is ever used in another team's turn.
--
--   wum.web.method     mod.mentat.state | options | order | answer. They only validate and store: every search runs in THINK
--   wum.web.channel    mod.mentat.remote: {kind = "turn" | "options" | "result", ...}
--
-- The turn key is "<match serial>:<turns started>". The serial is wum.game.match().matchSerial where the game gives it, else
-- the number of matches this mod has seen start: a client takes the key from mod.mentat.state and never builds it.
do
  REMOTE.PERSONA = "companion"
  local WAIT = 25000            -- ms of the turn left when the phone's player must have answered
  -- Waited past that: the helper takes a move that was tapped in time up to 3 s late, and a second hands it over.
  REMOTE.GRACE = 4000
  local DEFAULT = "kWeaponBazooka"
  REMOTE.DEFAULT = DEFAULT
  REMOTE.STOPS = 3              -- points an order may name, walked in order

  local matches = 0
  local cur                     -- the turn in play: {key, index, team, worm, yours, phase, playing, answer, order, options, ready}
  local last                    -- the last phone turn's result
  local results = {}            -- phone team -> its last result
  local pending = {}            -- phone team (ANY: none was known) -> {"next" or a turn key -> an order for a turn that has not started}
  local ANY = -1
  local mine = {}               -- phone teams that had a turn on this machine
  local noted = {}              -- teams the notes called companions in this match: a team stays one when it is dead
  local others = {}             -- companion teams another machine plays
  local channel

  -- How far a phone team's worm may walk: 250 units at level 1 to 1000 at level 6.
  function REMOTE.walkLimit(level) return 100 + 150 * level end

  -- The walk limit of each level, 1 to 6, for the phone's map: rings round the worm. Units walked, so a straight line is the
  -- most it can ever come to ("at best"): the ground's ups and downs and the way round take their share.
  function REMOTE.reach()
    local out = {}
    for level = 1, LEVELS.COUNT do out[level] = REMOTE.walkLimit(level) end
    return out
  end

  -- The families whose shell goes off once, where it lands or on its fuse: a ring of its blast on the map means something.
  -- Not a gun, a blow, an airstrike, bomblets or a burst after the first: those have no one ring.
  local ONE_BLAST = {parabolic = true, ["fuse/bounce"] = true, placed = true, homing = true}

  -- The radius of an item's one blast (whole units), or nil when it has none of that kind. The game's own numbers, read as a
  -- phone's order reads them (the item's own, with its hint).
  function REMOTE.blast(name)
    local k = KNOW.get(name)
    if not k or k.layer == "unknown" then return nil end
    local _, family = FAMILY.of(k)
    if not ONE_BLAST[family] then return nil end
    local W = PHYS.weapon(name, k.hint)
    if not W or W.class ~= "payload" or W.bomblets or W.bursts or (W.damageRadius or 0) <= 0 then return nil end
    return math.floor(W.damageRadius + 0.5)
  end

  -- The player's stop, in ms of the turn left (half of a turn too short for that). The wait itself ends GRACE later.
  function REMOTE.stopAt(turnMs) return turnMs > 0 and turnMs < 2 * WAIT and turnMs // 2 or WAIT end

  local function match() return wum.game.match and wum.game.match() end
  function REMOTE.key(index)
    local m = match()
    return tostring(m and m.matchSerial or matches) .. ":" .. tostring(index)
  end

  local function note(team)
    local notes = wum.game.notes("mentat") or {}
    return notes["team." .. team]
  end

  -- The teams played from a phone here, by slot, dead ones too: who plays which is told by the place in this list. Another
  -- machine's phone team is not this one's: online every player may have one.
  local function phoneTeams()
    local away = {}
    for _, t in ipairs(wum.game.teams and wum.game.teams() or {}) do
      -- Online, `local` is false for every computer's team; `pilot` marks the ones played here.
      if t["local"] == false and not t.pilot then away[t.slot] = true end
    end
    for key, n in pairs(wum.game.notes("mentat") or {}) do
      local k = math.tointeger(tonumber(key:match("^team%.(%d+)$")))
      if k and n.persona == REMOTE.PERSONA then noted[k] = true end
    end
    local out = {}
    for k in pairs(mine) do out[#out + 1] = k end
    for k in pairs(noted) do
      if not mine[k] and not others[k] and not away[k] then out[#out + 1] = k end
    end
    table.sort(out)
    return out
  end
  local function isPhoneTeam(team)
    for _, k in ipairs(phoneTeams()) do
      if k == team then return true end
    end
    return false
  end

  -- Whether any team is played from a phone here (asked every frame).
  function REMOTE.any() return next(mine) ~= nil or #phoneTeams() > 0 end

  -- The phone team whose turn it is, else the one that comes next by slot (one with living worms, if any has), or nil.
  local function phoneTeam()
    local teams, now = phoneTeams(), cur and cur.team
    if #teams < 2 then return teams[1] end
    local alive = {}
    for _, w in ipairs(wum.game.worms and wum.game.worms() or {}) do
      if w.alive then alive[w.team] = true end
    end
    local after, first
    for _, k in ipairs(teams) do
      if k == now then return k end
      if alive[k] then
        first = first or k
        if now and k > now then after = after or k end
      end
    end
    return after or first or teams[1]
  end
  REMOTE.team = phoneTeam

  -- Living worms of another alliance than `team`'s, by slot.
  function REMOTE.enemies(team)
    local side = {}
    for _, t in ipairs(wum.game.teams and wum.game.teams() or {}) do side[t.slot] = t.alliance or t.slot end
    local out = {}
    for _, w in ipairs(wum.game.worms() or {}) do
      if w.alive and (side[w.team] or w.team) ~= (side[team] or team) then out[w.slot] = w end
    end
    return out
  end

  local function publish(msg)
    if not channel then return end
    local ok, err = pcall(channel.publish, channel, msg)
    if not ok then U.log("error", "remote: publish", tostring(err)) end
  end

  local function msLeft()
    local m = match()
    if not (cur and m) then return 0 end
    local started
    if cur.yours then
      started = cur.playing
    else
      local t = wum.game.turn()
      started = t and (t.phase == "play" or t.phase == "retreat")
    end
    -- A clock that never starts (REMOTE.playing): the helper takes REMOTE.stopAt off what is told here and takes an answer
    -- by what remains, so while ordering that remainder is the time to EXEC's stand-in stop.
    local own = started and cur.clock
    if own then
      local now = wum.game.tick() * 20
      if cur.phase == "ordering" then return math.max(0, REMOTE.stopAt(m.turnMs or 0) + own.stop - now) end
      return math.max(0, own.ends - now)
    end
    return math.max(0, started and m.turnMsLeft or m.turnMs or 0)    -- the clock is stale until play starts
  end

  local function publishTurn()
    if not cur then return end
    publish{kind = "turn", turn = cur.key, phase = cur.phase, yours = cur.yours, msLeft = msLeft(), team = phoneTeam(), turnTeam = cur.team}
  end

  local function point(d) return {d.x, d.y, d.z} end
  local function orderOut(o)
    if not o then return nil end
    local out = {turn = o.turn, dest = o.dest and point(o.dest) or nil, weapon = o.weapon, target = o.target, hide = o.hide and point(o.hide) or nil}
    if o.stops then
      out.stops = {}
      for i, s in ipairs(o.stops) do out.stops[i] = point(s) end
    end
    if o.move then out.fire = false end
    return out
  end

  -- ------------------------------------------------------------ what an order may name
  -- A weapon of v1: one that is aimed at an enemy worm. A turn utility is not (the Starburst kills the worm that rides it), a girder is not,
  -- nor the Binoculars, nor what only moves the worm (Jetpack, Parachute, Ninja Rope).
  local NOT_AIMED = {girder = true, flight = true, rope = true}
  function REMOTE.aimable(k)
    local model, family = FAMILY.of(k)
    if not model or NOT_AIMED[family] or (k.share or k.key) == "Binoculars" then return false end
    return family ~= "turn utility"
  end

  -- Its weapon or target code when the order cannot be, else nil. What is not known yet is checked when the turn starts.
  -- now: it is for the turn in play; else team: the team whose turn is still to come (nil: not known).
  local function refusal(o, now, team)
    -- the list is every weapon the team can aim and every enemy: whether there is a shot is only known where it is taken
    local options = now and cur.options
    local entry
    if o.weapon then
      local k = KNOW.items and KNOW.items[o.weapon] or KNOW.STOCK[o.weapon]
      if not k or not REMOTE.aimable(k) then return "bad_weapon" end
      if now then
        local ammo = wum.game.ammo and wum.game.ammo(cur.team)
        if ammo and next(ammo) and (ammo[o.weapon] or 0) == 0 then return "bad_weapon" end
      end
      if options then
        for _, w in ipairs(options) do
          if w.id == o.weapon then entry = w end
        end
        if not entry then return "bad_weapon" end
      end
    end
    if o.target then
      if now then team = cur.team end
      if team and not REMOTE.enemies(team)[o.target] then return "bad_target" end
      if entry then
        local listed = false
        for _, slot in ipairs(entry.targets) do listed = listed or slot == o.target end
        if not listed then return "bad_target" end
      end
    end
  end

  -- An order checked again as things are now: what no longer holds is left out, and kept in `asked` (the attack goes on without).
  local function recheck(o)
    if not o then return nil end
    local why = refusal(o, true)
    if why then o.asked = o.asked or {weapon = o.weapon, target = o.target} end
    if why == "bad_target" then
      o.target, o.gone = nil, o.gone or "target_gone"
    elseif why == "bad_weapon" then
      o.weapon, o.gone = nil, o.gone or "weapon_gone"
    end
    if why then
      U.log("info", "remote: order for " .. cur.key .. " no longer holds: " .. why)
      return recheck(o)
    end
    return o
  end

  -- ------------------------------------------------------------ the web methods
  local function finite(v) return type(v) == "number" and v == v and v > -1e6 and v < 1e6 end
  local function no(code) return {ok = false, code = code} end

  local function place(d)
    if type(d) ~= "table" or #d ~= 3 or not (finite(d[1]) and finite(d[2]) and finite(d[3])) then return nil end
    return {x = d[1], y = d[2], z = d[3]}
  end

  local function parse(p)
    local o = {turn = p.turn}
    if p.dest ~= nil then
      o.dest = place(p.dest)
      if not o.dest then return nil, "bad_target" end
    end
    if p.stops ~= nil then
      if type(p.stops) ~= "table" or #p.stops > REMOTE.STOPS then return nil, "bad_target" end
      for i, d in ipairs(p.stops) do
        o.stops = o.stops or {}
        o.stops[i] = place(d)
        if not o.stops[i] then return nil, "bad_target" end
      end
    end
    if p.fire == false then                     -- a move only: it names somewhere to go, and nothing to fire
      if not (o.stops or o.dest) then return nil, "bad_target" end
      o.move = true
      return o
    end
    -- "Then hide here": where the worm runs to after its shot. A move only has no shot, and keeps none (above).
    if p.hide ~= nil then
      o.hide = place(p.hide)
      if not o.hide then return nil, "bad_target" end
    end
    if p.weapon ~= nil then
      if type(p.weapon) ~= "string" or #p.weapon > 64 then return nil, "bad_weapon" end
      o.weapon = p.weapon
    end
    if p.target ~= nil then
      local t = math.type(p.target) and math.tointeger(p.target)
      if not t or t < 0 or t > 63 then return nil, "bad_target" end
      o.target = t
    end
    return o
  end

  local function samePlace(x, y) return x == y or (x and y and x.x == y.x and x.y == y.y and x.z == y.z) or false end
  local function same(a, b)
    local x, y = a.stops or {}, b.stops or {}
    if a.weapon ~= b.weapon or a.target ~= b.target or a.move ~= b.move or #x ~= #y or not samePlace(a.dest, b.dest)
      or not samePlace(a.hide, b.hide) then
      return false
    end
    for i = 1, #x do
      if not samePlace(x[i], y[i]) then return false end
    end
    return true
  end

  function REMOTE.order(p)
    local turn = type(p) == "table" and p.turn
    if type(turn) ~= "string" or #turn > 32 then return no("stale_turn") end
    local now = cur and cur.key == turn
    local team = p.team
    if team ~= nil then                           -- only for a phone team of this machine, and in its own turn
      team = math.type(team) and math.tointeger(team)
      if not team or not isPhoneTeam(team) or now and team ~= cur.team then return no("not_your_turn") end
    end
    if not now and turn ~= "next" then            -- a turn still to come, of this match
      local serial, index = turn:match("^(%d+):(%d+)$")
      local here, at = REMOTE.key(0):match("^(%d+):"), cur and cur.index or 0
      if serial ~= here or tonumber(index) <= at then return no("stale_turn") end
    end
    local o, why = parse(p)
    if not o then return no(why) end
    if now then
      if not cur.yours then return no("not_your_turn") end
      if cur.phase ~= "ordering" then return no("too_late") end
    end
    -- For a turn to come: the named team's. With none named, the only phone team's, or the one REMOTE.state calls `team`.
    team = team or phoneTeam()
    local box = pending[team or ANY] or {}
    local old
    if now then old = cur.order else old = box[turn] end
    if old and same(old, o) then return {ok = true, code = "duplicate"} end
    why = refusal(o, now, team)
    if why then return no(why) end
    if now then
      cur.order = o
    else
      local n = 0
      for _ in pairs(box) do n = n + 1 end
      if n >= 8 and not box[turn] then box = {} end
      box[turn], pending[team or ANY] = o, box
    end
    return {ok = true, code = "ok"}
  end

  function REMOTE.answer(p)
    local turn, level = type(p) == "table" and p.turn, type(p) == "table" and p.level
    if not cur or turn ~= cur.key then return no("stale_turn") end
    if not cur.yours then return no("not_your_turn") end
    level = math.type(level) and math.tointeger(level)
    if not level or level < 0 or level > LEVELS.COUNT then return no("bad_level") end     -- 0: below zero
    if cur.answer then
      return {ok = cur.answer == level, code = "duplicate"}
    end
    if cur.phase ~= "ordering" then return no("too_late") end
    cur.answer = level
    return {ok = true, code = "ok"}
  end

  function REMOTE.state()
    local out = {v = 1, phase = cur and cur.phase or "waiting", yours = cur and cur.yours or false, msLeft = msLeft(),
      team = phoneTeam(), result = last, phones = phoneTeams()}
    for _, k in ipairs(out.phones) do
      if results[k] then
        out.results = out.results or {}
        out.results[#out.results + 1] = results[k]
      end
    end
    if cur then
      out.turn, out.turnTeam = cur.key, cur.team
      if cur.yours then out.worm, out.order, out.level = cur.worm, orderOut(cur.order), cur.level end
    end
    return out
  end

  -- What the PC screen may say of the phone's turn: only the stage, and the level once it is chosen, never the weapon, the target
  -- or the points (opponents in the room can see this screen). Returns nil when the turn on this machine is not a phone's.
  --   {stage = "planning"}                 no order yet
  --   {stage = "puzzle", msLeft = ms}      an order is in, the level is not; ms: to the player's stop, as the phone shows it
  --   {stage = "level", level = 0 to 6, answered = bool}  the level is chosen (0 is "below zero"); it stays until the turn is
  --                                        over. answered: false when no answer came in time and the turn plays level 1
  function REMOTE.stage(team)
    if not (cur and cur.yours and (team == nil or cur.team == team)) then return nil end
    if cur.phase == "ordering" then
      if cur.answer then return {stage = "level", level = cur.answer, answered = true} end
      if cur.order then
        local m = match()
        return {stage = "puzzle", msLeft = math.max(0, msLeft() - REMOTE.stopAt(m and m.turnMs or 0))}
      end
      return {stage = "planning"}
    end
    if cur.phase == "acting" and cur.level then return {stage = "level", level = cur.level, answered = cur.answer ~= nil} end
    return nil
  end

  local function optionsBody()
    -- finds: an attack order finds its shot by itself (73_seek.lua)
    -- reach: each level's walk limit, for the rings round the worm on the phone's map. hide: an attack order may say where to
    -- hide after the shot
    return {turn = cur.key, team = cur.team, worm = cur.worm, ready = cur.ready or false, weapons = cur.options or {}, stops = REMOTE.STOPS, finds = true,
      searched = cur.searched or nil, reach = REMOTE.reach(), hide = true}
  end
  function REMOTE.options(p)
    local turn = type(p) == "table" and type(p.turn) == "string" and p.turn or nil
    local code = (not cur or turn ~= cur.key) and "stale_turn" or not cur.yours and "not_your_turn"
    if code then return {turn = turn, ready = false, weapons = {}, code = code} end
    return optionsBody()
  end

  -- ------------------------------------------------------------ the searches (in THINK's coroutine)
  local function graph(world)
    for _ = 1, 3000 do
      if NAV.step() then break end
      coroutine.yield("nav")
    end
    world.nav = NAV.graph
  end

  -- "weapon" from "kWeaponHolyHandGrenade": "Holy Hand Grenade".
  local function title(key) return (tostring(key):gsub("^k%u%l+", ""):gsub("(%l)(%u)", "%1 %2")) end

  -- The options of a turn: THINK.start{run = REMOTE.search, key = the turn's}. First what there is to choose, then which of
  -- it has a shot from where the worm stands, then which has one after a walk. What is known is kept as it is found: the turn
  -- uses it, however early the answer comes.
  function REMOTE.search(world, o)
    REMOTE.setOptions(o.key, PLAN.listing(world, o), false)
    graph(world)
    world.turnMs, world.clock = 60000, world.clock    -- the turn's clock is not running yet
    local store = SEEK.store(world.me.pos)
    if cur and cur.key == o.key then cur.scout, cur.searched = store, nil end
    local list = PLAN.options(world, o, function(name, slot, how, own, cut)
      local key = SEEK.key(name, slot)
      store.here[key], store.own[key], store.cut[key] = how, own or nil, cut or nil
    end)
    REMOTE.setOptions(o.key, list, true)
    SEEK.scout(world, o, store, function() REMOTE.setOptions(o.key, list, true, store) end)
    return list
  end

  -- What the searches have found of the turn's shots (SEEK.store), or nil.
  function REMOTE.scouted(T) return cur and cur.key == T.key and cur.scout or nil end

  -- list: PLAN.listing's (ready false) or PLAN.options'. store: SEEK.scout's, as far as it has come (`done` at its end).
  function REMOTE.setOptions(key, list, ready, store)
    if not (cur and cur.key == key and cur.yours) then return end
    if ready == nil then ready = true end
    local out, clear = {}, 0
    cur.blasts = cur.blasts or {}           -- the weapons' blasts are read once a turn: false for one that has none
    local blasts = cur.blasts
    for _, e in ipairs(list) do
      -- walk: the targets it can hit after a walk, as far as is known, and the level each asks for. none: those it cannot hit
      -- from anywhere. One in no list is not known: the search has not come to it, or did not find out
      local walk, levels, none
      if store then
        walk, levels, none = {}, {}, {}
        for _, slot in ipairs(e.targets) do
          local key = SEEK.key(e.name, slot)
          local w = store.walk[key]
          if w then walk[#walk + 1], levels[#levels + 1] = slot, w.level
          elseif w == false and not store.here[key] then none[#none + 1] = slot end
        end
      end
      if blasts[e.name] == nil then blasts[e.name] = REMOTE.blast(e.name) or false end
      -- blast: the radius of its one blast, for the circle round the target on the phone's map
      out[#out + 1] = {id = e.name, name = title(e.key or e.name), ammo = e.ammo, targets = e.targets,
        here = ready and (e.here or e.targets) or nil, walk = walk, walkLevel = levels, none = none, blast = blasts[e.name] or nil}
      if ready and #(e.here or e.targets) > 0 then clear = clear + 1 end
    end
    cur.options, cur.ready, cur.searched = out, ready, store and store.done or nil
    U.log("info", string.format("remote: %d weapons to choose from in turn %s%s", #out, key,
      store and (store.done and string.format(", walks searched too (%d work)", store.work) or ", walks being searched")
        or ready and string.format(", %d with a shot from here", clear) or " (shots not searched yet)"))
    local msg = optionsBody()
    msg.kind = "options"
    publish(msg)
  end

  -- The walk to the next chosen point: THINK.start{run = REMOTE.route, stops, budget, maxMs} (63_move.lua, MOVE.tour).
  function REMOTE.route(world, o)
    graph(world)
    return MOVE.tour(world, LEVELS.get(o.level), o)
  end

  -- ------------------------------------------------------------ the turn, as EXEC plays it
  function REMOTE.isPhone(player) return player ~= nil and player.persona == REMOTE.PERSONA end

  function REMOTE.begin(T)
    if not (cur and cur.key == T.key) then cur = {key = T.key, index = T.index} end
    cur.team, cur.worm, cur.yours, cur.phase = T.team, T.worm, true, "ordering"
    mine[T.team] = true
    -- an order from before any phone team was known can only be the one phone team's
    local box, any = pending[T.team] or {}, #phoneTeams() == 1 and pending[ANY] or {}
    cur.order = cur.order or box[T.key] or any[T.key] or box.next or any.next    -- cur.order: given since the turn began
    box[T.key], box.next, pending[ANY] = nil, nil, nil
    cur.order = recheck(cur.order)
    publishTurn()
  end

  -- clock: for a turn whose own never starts, {stop, ends}: when the player's time and the turn are taken to end (sim ms).
  function REMOTE.playing(clock)
    if not cur then return end
    cur.playing, cur.clock = true, clock
    publishTurn()
  end

  function REMOTE.answered(T) return cur and cur.key == T.key and cur.answer or nil end

  -- The wait is over: nothing is taken any more. Returns the order to carry out, or nil.
  function REMOTE.acting(T, level)
    if not (cur and cur.key == T.key) then return nil end
    cur.phase, cur.level = "acting", level
    cur.order = recheck(cur.order)
    publishTurn()
    return cur.order
  end

  -- The turn is over for us. Once.
  function REMOTE.finish(T)
    if not T.phone or T.finished then return end
    T.finished = true
    local fired = T.fired or T.pressed and T.shooting or nil   -- the second: the turn ended with the shot still being played
    -- arrived: a walk was asked for, and made. shot: what SEEK found for the order, when it was that
    local shot = fired and T.shot
    local reason = T.reason or "turn_ended"
    -- below zero: whatever else happened, the result says whether the worm managed to fire at its own feet
    if T.sabotage then reason = fired and "self_destruct" or "self_destruct_failed" end
    last = {turn = T.key, team = T.team, level = T.governed or 1, arrived = T.stops ~= nil and T.arrived or false, fired = fired ~= nil,
      weapon = fired or T.want, reason = reason, move = T.move or nil,
      stops = T.stops and {table.unpack(T.stops)} or nil}
    -- hid: an order that said where to hide after the shot; whether the worm got there (nil when it said nothing, below zero,
    -- or when nothing was fired: there was no shot to hide from)
    if T.hide and fired then last.hid = T.hid == true end
    if shot then
      last.target, last.closer = shot.slot, T.closer or nil
      if T.asked and (T.asked.weapon and T.asked.weapon ~= shot.item or T.asked.target and T.asked.target ~= shot.slot) then
        last.asked, last.why = {weapon = T.asked.weapon, target = T.asked.target}, shot.why
      end
    end
    -- what the walk brought in: only what the player saw happen
    local haul = T.haul
    if haul then
      if haul.count > 0 then last.crates = haul.count end
      if haul.health > 0 then last.health = haul.health end
      local keys = {}
      for k in pairs(haul.gained) do keys[#keys + 1] = k end
      table.sort(keys)
      for _, k in ipairs(keys) do
        last.gained = last.gained or {}
        last.gained[#last.gained + 1] = {id = k, name = title(k), count = haul.gained[k]}
      end
    end
    results[T.team] = last
    U.log("info", string.format("remote: turn %s level %s arrived %s fired %s %s (%s) crates %d health %d", last.turn,
      tostring(last.level), tostring(last.arrived), tostring(last.fired), tostring(last.weapon), last.reason,
      last.crates or 0, last.health or 0))
    if cur and cur.key == T.key then
      cur.phase = "done"
      publishTurn()
    end
    local msg = {kind = "result"}
    for k, v in pairs(last) do msg[k] = v end
    publish(msg)
  end

  -- ------------------------------------------------------------ the match's turns
  U.on("melange.turn", function(e)
    cur = {key = REMOTE.key(e.index), index = e.index, team = e.team, worm = e.worm, yours = false, phase = "waiting"}
    local n = e.ai and e.team and note(e.team)
    if n and n.persona == REMOTE.PERSONA then
      if e.pilot then
        mine[e.team] = true
        -- (a fallback turn is played by the game's own AI: nothing of the phone's is taken)
        if not e.fallback then cur.yours, cur.phase = true, "ordering" end
      elseif not e.fallback then
        others[e.team] = true
      end
    end
    for _, box in pairs(pending) do
      for turn in pairs(box) do
        local index = tonumber(turn:match(":(%d+)$"))
        if index and index < e.index then box[turn] = nil end
      end
    end
    if not cur.yours then publishTurn() end     -- ours is told by REMOTE.begin, with the order that was waiting
  end)

  local function reset() cur, last, results, pending, mine, noted, others = nil, nil, {}, {}, {}, {}, {} end
  U.on("melange.match.start", function()
    matches = matches + 1
    reset()
  end)
  U.on("melange.match.end", reset)

  if wum.web and wum.web.method then
    local ok, err = pcall(function()
      channel = wum.web.channel("remote")
      for _, name in ipairs{"state", "options", "order", "answer"} do wum.web.method(name, REMOTE[name]) end
    end)
    if not ok then U.log("warn", "remote: no phone methods: " .. tostring(err)) end
  end
end
