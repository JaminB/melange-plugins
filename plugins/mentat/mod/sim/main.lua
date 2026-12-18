-- Mentat, the sim side (Lua 5.0, the match VM: no "#", no "%" operator, no string methods). Runs on every peer.
--
-- Moods and taunts. Every peer's sim works them out from the same sim state and wum.sim.random, and hands them to its own
-- client with wum.sim.note. Nothing goes over the network: a replicated message would arrive once from each peer.
-- In a match without a roster this file stops at once: it subscribes to nothing, draws nothing and says nothing.
--
-- Notes (client: wum.game.notes("mentat")):
--   team.<k>   {persona, level, seed}: the computer plays team k
--   mood.<k>   {target, fear, rage, pride}: target = the team that hurt k most (-1 none); the rest 0 to 100
--   say        {n, team, worm, event, line, about}: worm says line (1 to 8) of client/taunts.lua's event lines. n counts the
--              match's taunts; about = the team it is about (-1 none)
--
-- Health is read every POLL ticks, and what went is the work of the team whose turn it is (until the next turn starts). The
-- sim cannot see the sides: the client drops a taunt at an ally, and the planner a grudge against one.

local LINES = 8           -- of each event in client/taunts.lua
local TEAMS = 8
local POLL = 25
local COOL_TEAM = 400     -- ticks between two taunts of a team
local COOL_ALL = 200      -- and of any two teams
local PER_TURN = 2        -- taunts of a team in one turn
local TURN_WAIT = 100     -- a turn's opening line comes this long after its start
local HURT = 12           -- less is poison or a stumble: nobody minds
local BIG = 40
local MOVED = 8           -- units a worm was thrown without losing health: a near miss

-- How talkative a persona is, per cent. One that is not here (neutral, a human's seat) never talks.
local TALK = { sardaukar = 60, tactician = 25, fremen = 35, reaver = 95, ["bene-gesserit"] = 60, swordmaster = 80,
               smuggler = 85, navigator = 45 }
-- rank: the first of several things at once. chance: per cent, times the persona's.
local EVENTS = {
    exec   = { rank = 1,  chance = 150 },   -- it executes a worm (Kindjal)
    drown  = { rank = 2,  chance = 150 },   -- it drowns an enemy
    kill   = { rank = 3,  chance = 140 },   -- it kills one
    ally   = { rank = 4,  chance = 130 },   -- it lost a worm
    cursed = { rank = 5,  chance = 150 },   -- the sand has its worms (Sandtide)
    big    = { rank = 6,  chance = 120 },   -- it hurt an enemy badly
    hit    = { rank = 7,  chance = 80 },    -- it was hurt
    plugin = { rank = 8,  chance = 80 },    -- it fires a plugin's weapon
    miss   = { rank = 9,  chance = 80 },    -- it was nearly hit
    turn   = { rank = 10, chance = 60 },    -- its turn starts
}

if not (wum.sim.cpu and wum.sim.note) then return end
do
    local c, why = wum.sim.cpu(0)
    if not c and why == "no roster" then return end
end

-- All state is in storage, which Wormsign hashes.
local S = wum.sim.storage
S.n = 0             -- taunts so far
S.lastAll = -10000
S.turn = -1         -- the team whose turn it is, or was last
S.turns = 0
S.hp = {}           -- slot -> health at the last read (0: dead)
S.at = {}           -- "x<slot>", "y", "z": where it stood when the turn started
S.hurt = {}         -- slot -> health lost this turn
S.big = false       -- this turn has had its big hit
S.full = {}         -- team -> its health at the first turn
S.team = {}         -- team -> {last = tick of its last taunt, said = in this turn, rage}
S.grudge = {}       -- team * TEAMS + other -> points
S.curse = 0         -- the last Sandtide curse seen
S.seat = {}         -- team -> 1 while its notes are out: a computer's team (a person's seat the computer plays too)

local function cpu(k)
    local c = wum.sim.cpu(k)
    if c and (c:isRoster() or c:taken()) then return c end
    return nil
end

local function number(id)
    local v = wum.sim.getData(id)
    if type(v) == "number" then return math.floor(v) end
    return -1
end

local function state(k)
    if not S.team[k] then S.team[k] = { last = -10000, said = 0, rage = 0 } end
    return S.team[k]
end

local function teamOf(slot)
    local w = wum.sim.worm(slot)
    if not w then return -1 end
    local k = w:team()
    return k or -1
end

local function speaks(slot, k)
    if not slot or slot < 0 then return false end
    local w = wum.sim.worm(slot)
    return w and w:alive() and w:team() == k
end

-- Team k's worm that does the talking: the one asked for, or its first alive.
local function voiceOf(k, slot)
    if speaks(slot, k) then return slot end
    local slots, n = wum.sim.worms()
    for i = 1, n or 0 do
        if speaks(slots[i], k) then return slots[i] end
    end
    return nil
end

local function say(k, event, slot, about)
    local c = cpu(k)
    local talk = c and TALK[c:persona()]
    if not talk then return end
    local t, now = state(k), wum.sim.tick()
    if now - S.lastAll < COOL_ALL or now - t.last < COOL_TEAM or t.said >= PER_TURN then return end
    slot = voiceOf(k, slot)
    if not slot then return end
    if wum.sim.random(100) > talk * EVENTS[event].chance / 100 then return end
    local key = "line." .. event
    local line = wum.sim.random(LINES)
    if line == t[key] then line = math.mod(line, LINES) + 1 end     -- not the same one twice running
    t[key] = line
    t.last, t.said = now, t.said + 1
    S.lastAll = now
    S.n = S.n + 1
    wum.sim.note("say", { n = S.n, team = k, worm = slot, event = event, line = line, about = about or -1 })
    wum.log.info(string.format("mentat: say n=%d turn=%d team=%d worm=%d event=%s line=%d tick=%d", S.n, S.turns, k, slot,
        event, line, now))
end

-- Reads every worm's health. What happened comes out as taunts, the weightiest first.
local function look()
    local slots, n = wum.sim.worms()
    local lost, living, struck = {}, 0, 0
    for i = 1, n or 0 do
        local slot = slots[i]
        local w = wum.sim.worm(slot)
        if w then
            local hp, st = 0, w:state()
            if w:alive() then hp = w:health() or 0 end
            local was = S.hp[slot]
            if was and was > 0 then
                living = living + 1
                if hp < was then
                    struck = struck + 1
                    table.insert(lost, { slot = slot, team = teamOf(slot), by = was - hp, dead = hp == 0, wet = st == 8 })
                end
            end
            S.hp[slot] = hp
        end
    end
    if struck == 0 or (living >= 4 and struck == living) then return end    -- everyone at once: sudden death
    local by = S.turn
    if by < 0 then return end
    local out = {}
    local function add(k, event, slot, about)
        table.insert(out, { rank = EVENTS[event].rank, at = table.getn(out), k = k, event = event, slot = slot, about = about })
    end
    local me = number("ActiveWormIndex")
    for i = 1, table.getn(lost) do
        local l = lost[i]
        S.hurt[l.slot] = (S.hurt[l.slot] or 0) + l.by
        if l.team ~= by and l.by >= HURT then
            local g = l.team * TEAMS + by
            S.grudge[g] = (S.grudge[g] or 0) + l.by
        end
        if l.dead then
            if l.team ~= by then
                if l.wet then add(by, "drown", me, l.team) else add(by, "kill", me, l.team) end
            end
            local t = state(l.team)
            t.rage = math.min(100, t.rage + 40)
            add(l.team, "ally", nil, -1)
        elseif l.team ~= by then
            if S.hurt[l.slot] >= BIG and not S.big then
                S.big = true
                add(by, "big", me, l.team)
            end
            if l.by >= HURT then add(l.team, "hit", l.slot, by) end
        end
    end
    table.sort(out, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        return a.at < b.at
    end)
    for i = 1, table.getn(out) do say(out[i].k, out[i].event, out[i].slot, out[i].about) end
end

-- The worms the last turn threw without hurting them.
local function nearMisses()
    local slots, n = wum.sim.worms()
    for i = 1, n or 0 do
        local slot = slots[i]
        local w, x0 = wum.sim.worm(slot), S.at["x" .. slot]
        if w and x0 and w:alive() and w:team() ~= S.turn and not S.hurt[slot] then
            local x, y, z = w:pos()
            local dx, dy, dz = x - x0, y - S.at["y" .. slot], z - S.at["z" .. slot]
            if dx * dx + dy * dy + dz * dz > MOVED * MOVED then say(w:team(), "miss", slot, S.turn) end
        end
    end
end

local function moods()
    local sum, teams = {}, 0
    for k = 0, TEAMS - 1 do sum[k] = 0 end
    local slots, n = wum.sim.worms()
    for i = 1, n or 0 do
        local k = teamOf(slots[i])
        if k >= 0 and k < TEAMS then sum[k] = sum[k] + (S.hp[slots[i]] or 0) end
    end
    local all = 0
    for k = 0, TEAMS - 1 do
        if sum[k] > 0 then teams = teams + 1 end
        all = all + sum[k]
        if not S.full[k] and sum[k] > 0 then S.full[k] = sum[k] end
    end
    for k = 0, TEAMS - 1 do
        local c = cpu(k)
        if c and sum[k] > 0 then
            local target, most = -1, 0
            for o = 0, TEAMS - 1 do
                local g = S.grudge[k * TEAMS + o] or 0
                if g > most and sum[o] > 0 then target, most = o, g end
            end
            local fear = math.max(0, math.min(100, math.floor((S.full[k] - 2 * sum[k]) * 125 / S.full[k])))
            local pride = 0
            if teams > 1 then
                pride = math.max(0, math.min(100, math.floor(100 * sum[k] * (teams - 1) / math.max(1, all - sum[k])) - 100))
            end
            wum.sim.note("team." .. k, { persona = c:persona(), level = c:level(), seed = c:seed(), taken = c:taken() })
            S.seat[k] = 1
            local m = { target = target, fear = fear, rage = state(k).rage, pride = pride }
            wum.sim.note("mood." .. k, m)
            wum.log.info(string.format("mentat: mood turn=%d team=%d target=%d fear=%d rage=%d pride=%d", S.turns, k, target, fear,
                m.rage, pride))
        elseif not c and S.seat[k] then
            -- a person's seat the computer played has been given back: it is no computer's team any more
            S.seat[k] = nil
            wum.sim.note("team." .. k, nil)
            wum.sim.note("mood." .. k, nil)
        end
    end
end

wum.events.on("sim.turnStarted", function()
    look()
    if S.turn >= 0 then
        nearMisses()
        -- old grudges and anger fade, a little after each of the team's own turns
        local t = state(S.turn)
        t.rage = math.max(0, t.rage - 20)
        for o = 0, TEAMS - 1 do
            local g = S.turn * TEAMS + o
            if S.grudge[g] then S.grudge[g] = math.floor(S.grudge[g] * 0.6) end
        end
    end
    S.turns = S.turns + 1
    S.turn = number("CurrentTeamIndex")
    S.hurt, S.at, S.big = {}, {}, false
    for k = 0, TEAMS - 1 do
        if S.team[k] then S.team[k].said = 0 end
    end
    local slots, n = wum.sim.worms()
    for i = 1, n or 0 do
        local w = wum.sim.worm(slots[i])
        if w then
            local x, y, z = w:pos()
            S.at["x" .. slots[i]], S.at["y" .. slots[i]], S.at["z" .. slots[i]] = x, y, z
        end
    end
    moods()
    local turn, k = S.turns, S.turn
    wum.sim.after(TURN_WAIT, function()
        if S.turns == turn and cpu(k) then say(k, "turn", number("ActiveWormIndex"), -1) end
    end)
end)

wum.sim.every(POLL, look)

-- A plugin's weapon (the melee clones have no such event).
if wum.sim.weapons then
    pcall(wum.sim.weapons.on, "fire", "*", function()
        if S.turn >= 0 then say(S.turn, "plugin", number("ActiveWormIndex"), -1) end
    end)
end

-- Kindjal.Spade "x,attacker,victim,...": an execution starts.
pcall(wum.events.on, "Kindjal.Spade", function(name, value)
    local _, _, a, v = string.find(tostring(value or ""), "^x,(%d+),(%d+)")
    if a then say(teamOf(tonumber(a)), "exec", tonumber(a), teamOf(tonumber(v))) end
end)

-- Sandtide.Curse "slots|hold|tick|intro,per,outro|status|team|seq", sent again at every turn start.
pcall(wum.events.on, "Sandtide.Curse", function(name, value)
    local _, _, slot, seq = string.find(tostring(value or ""), "^(%d+)[%d,]*|.*|(%d+)$")
    seq = tonumber(seq or "")
    if seq and seq > S.curse then
        S.curse = seq
        slot = tonumber(slot)
        say(teamOf(slot), "cursed", slot, -1)
    end
end)
