-- Sandtide, the sim side (Lua 5.0, the match VM; no "#", no "%" operator). Runs identically on every peer.
--
-- The Sandworms rules, as the simulation sees them:
--   1. The sand line. Once the land bounds can be read (wum.sim.land()), the line is fixed for the whole match at
--      base + lineHeight / 1000 * (maxY - base), where base is the lowest land that can be stood on: the water level
--      when the land box reaches under the water (Land.MinBounds.y is often far under it: -349 with the water at 0
--      on one quick-match map, which would put a minY-based line under the sea), else minY. It never moves, even
--      when the land is blown away.
--   2. The chess clock. Every team has its own hourglass of teamClockMs. It runs only while that team's own turn clock
--      runs: the debit is the decrease of the engine's TurnTimeRemaining, read every CLK_POLL ticks from sim.turnStarted
--      to GameLogic.Turn.Ended, and charged to the team that started the turn. Measured (st-01, offline and LocalNet):
--      TurnTimeRemaining holds the previous turn's leftover through the "Ready?" intro, is set to TurnTime at
--      Timer.HotSeatTimedOut, falls 20 ms a tick in play, and freezes from the fire press (before Weapon.Fired) through
--      retreat, settle and the turn end. So the intro, the shot's charge, the retreat and the settle cost a team
--      nothing, and ending a turn early stops its glass. A poll only counts a decrease of 1 to D_MAX ms: a reset to
--      TurnTime (an increase) or a jump to 0 (a turn ended by Timer.TurnTimedOut) is never charged.
--   3. The curse. At the GameLogic.Turn.Ended of the turn in which a team's glass empties, every alive worm of THAT
--      team that is at rest (state 0 or 6), below the line, not cursed yet and not freed is anchored for the rest of
--      the match, and the next turn start is held for INTRO + n * PER + OUTRO ticks so the clients can tour the new
--      victims. No other team is touched. With hungry on, the same check runs at each of that team's later turn ends
--      (a worm of it that comes to rest below the line later is cursed too); with hungry off each team is struck once.
--      With flagFall on, the turn ends the moment the glass empties (wum.sim.endTurn, Melange 0.18; skipped without it).
--      Freed worms (they tore their tail off: S.freed, set by the break-out) are immune and never re-anchored.
--   4. Breaking out. On its own turn a cursed worm may tear its tail off: JUMP opens a window, the aim picks a
--      technique, JUMP again confirms. The turn ends at once, the next turn start is held for the show, and at the
--      technique's TEAR tick the worm is freed, slowed (slowWalk, slowJump) and loses healthCost per mille of its
--      health. A break-out turn end has no curse check. See "breaking out" below.
--
-- The settings come from Landsraad's rules when a rules document is active (wum.sim.rulesHash() is set:
-- wum.sim.settings(), frozen for the match on every machine and hashed by Melange), else from mod/sim/tuning.lua, whose
-- copy sits between the "tuning.lua" markers below. They are read once, at load, and kept in locals.
--
-- Everything the sim decides here reads simulation state only (land bounds, the turn clock, the team index, worm
-- containers) at fixed points (sim-tick timers and the engine's own turn messages), so every machine debits the same
-- milliseconds and curses the same worms at the same tick. The state lives in wum.sim.storage, which Wormsign hashes.
--
-- Digest hygiene (the 1.0.1 lesson): on every tick where this script ran, Wormsign digests the script's globals and
-- wum.sim.storage (mod.sandtide.env). So the tuning values and the settings are locals (they are in the content hash or
-- the rules hash anyway), the storage table is not aliased as a global, the script defines no globals, and it runs only
-- on 1 tick in CLK_POLL while a turn is live (Melange 0.11.2 and later never demote a contributor, so that is safe), on
-- 1 in POLL until the line is known, and at the turn events. Anything kept only for the log or for client messages is
-- a local, never storage: it may differ between machines.
--
-- Messages to the clients (all sent with wum.sim.sendString; every peer's own sim sends them to its own client):
--
--   Sandtide.Line   "lineY|minY|maxY|teamClockMs|roundMs|phase"
--       lineY, minY, maxY: world Y with 2 decimals. teamClockMs: the full glass. roundMs: RoundTime (0 while unread).
--       phase: 0 = no team's glass is empty, 1 = some team's glass is empty, 2 = some team has cursed worms.
--       Sent when the line is first known, whenever the phase changes, and at every turn start.
--
--   Sandtide.Clock  "v1|active|c0,c1,c2,c3|flags|tick|full"
--       active: the team whose turn is live (from its sim.turnStarted to its Turn.Ended, intro included), or -1.
--       cN: ms left on team N's glass, -1 for a team slot that has no worms in the match. flags: an integer, 2 bits a
--       team: bit 2N = team N's glass is empty, bit 2N+1 = team N has had worms cursed. tick: the sim tick of the
--       values. full: teamClockMs. Sent at turn start, at turn end, at the first debit of a turn, every SEND_EVERY ticks
--       while a glass runs, and when a glass empties. Between sends a client may subtract its own live turn-clock
--       decrease (display only, by the same 1..D_MAX rule).
--
--   Sandtide.Curse  "slots|holdTicks|curseTick|intro,per,outro|status|team|seq"
--       One curse: the slots cursed by it, comma-separated, ordered by position in team, then slot ("" when none).
--       holdTicks: the tour's length in sim ticks (0 when there is none). curseTick: the sim tick of the curse (the turn
--       end; the hold itself starts at melange.turnHold). intro, per, outro: how the tour's ticks split (the k-th worm,
--       0-based, is toured from intro + k * per to intro + (k + 1) * per). status: "ok"; "spared" (the team's first
--       strike found nobody below the line: no hold); "nohold" (worms cursed, but holdTurn failed); "unavailable"
--       (Melange's WormAnchor is off or the game build is wrong: nobody is cursed). team: the cursed team. seq: the
--       curse's number in the match, from 1; there can be several curses per match, so a client dedupes by seq. Sent
--       at the curse, and the latest one again, identical, at every turn start (a copy that arrives after
--       curseTick + holdTicks means "show the final state, no tour"). A hungry re-check that finds nobody sends none.
--
--   Sandtide.State  "freed=slot:walk:jump,...|cursed=slot,...|brk=<the active break-out line, or ->"
--       The whole curse state, for a client that missed messages: every freed slot with its walk and jump per mille,
--       every cursed slot in curse order. Sent at every turn start.
--
--   Sandtide.Break  one line per step of a break-out (see "breaking out" below); id numbers the windows of the match:
--       "a,id,slot,tick,closeTick"   the window opened (the first JUMP); it closes at closeTick unless confirmed
--       "c,id,slot,why,tick"         the window closed without a break-out (why: backflip, timeout, fired, turnend,
--                                    state<n>, dead, unanchored, nohold:<reason>, endturn:<reason>, or a failed check)
--       "s,id,slot,tech,t0,tear,fin,x,y,z,yaw,hp0"
--                                    the break-out started at tick t0 (the turn ends now; the next turn start is held):
--                                    tech is rend, gnaw, shard or heave; the tail comes off at t0 + tear, the show ends
--                                    at t0 + fin; x, y, z, yaw: the worm (1 and 3 decimals); hp0: its health
--       "t,id,slot,tick,hp1"         the tail came off: the worm is free, slowed, and down to hp1
--       "e,id,slot,tick"             the break-out is over (the hold released)
--       "x,id,slot,why,tick"         the break-out was aborted (why: dead, drowning, noworm); the hold is released
--
--   Sandtide.Debug  received, not sent: test only (see onDebug).
--
-- Log lines (wum.log.info, the same text on every machine; tests parse them, so keep them stable):
--   sandtide: turn start team=<k> tick=<t>            sandtide: turn end team=<k> tick=<t>
--   sandtide: clock team=<k> ms=<left> running=<0|1> tick=<t>
--       one per team in the match, at every turn start (running=1 for the team whose turn it is) and every turn end
--       (running=0), after the turn line
--   sandtide: empty team=<k> tick=<t>
--   sandtide: curse team=<k> seq=<n> slots=<s,..> hold=<ticks> status=<status> tick=<t>
--   sandtide: break a tick=<t> slot=<s> id=<n>               sandtide: break c tick=<t> slot=<s> id=<n> why=<why>
--   sandtide: break s tick=<t> slot=<s> tech=<id> id=<n> how=<aim|random|fixed|debug> pitch=<rad|-> hp=<hp0>
--                     tear=<tick> end=<tick>
--   sandtide: break t tick=<t> slot=<s> tech=<id> id=<n> hp=<hp0>-><hp1>
--   sandtide: break e tick=<t> slot=<s> tech=<id> id=<n>     sandtide: break x tick=<t> slot=<s> tech=<id> id=<n> why=<why>
--   sandtide: break refused tick=<t> slot=<s> why=<why>     (a JUMP of a cursed worm that may not break out now)
--   sandtide: break fired tick=<t> slot=<s>                 (the first fire press of a cursed worm in play this turn)
--   sandtide: no curse check on a break-out turn end team=<k> tick=<t>

-- >>> tuning.lua (a verbatim copy of mod/sim/tuning.lua: edit that file, then run tools/sync_tuning.py)
local TUNING = (function()
-- Sandtide's match settings for a match without Landsraad rules (wum.sim.rulesHash() is nil): offline games, and
-- online games played without rules. When rules are active the sim reads wum.sim.settings() instead and ignores this.
--
-- These are the shipped defaults, the same values as the defaults of the match settings in spice.json. A test harness
-- may install a scaled copy (teamClockMs = 20000, say) on every machine of a match. Melange's content hash covers this
-- file and main.lua, so machines that carry different copies cannot play together.
--
-- The sim loads one file only (spice.json entry.sim), so mod/sim/main.lua carries a verbatim copy of this file between
-- its "tuning.lua" markers. After changing this file run `python plugins/sandtide/tools/sync_tuning.py`;
-- `sync_tuning.py --check` fails while the copy differs, and `sync_tuning.py --mod <installed mod> --tuning <file>`
-- installs a scaled copy into a game's Mods folder.
--
-- Lua 5.0, UTF-8 without a BOM. Whole numbers only (ms and per mille), never fractions.
return {
    teamClockMs = 180000,   -- each team's hourglass in ms; it runs only while that team's own turn clock runs
    hungry      = true,     -- once a team's glass is empty, its worms that come to rest below the line later are cursed
    flagFall    = false,    -- the turn ends the moment the team's glass empties (needs wum.sim.endTurn, Melange 0.18)
    lineHeight  = 250,      -- the sand line above the lowest land, per mille of the land's height range
    breakout    = true,     -- a cursed worm may tear its tail off (JUMP while trapped)
    technique   = "player", -- how it tears free: player (its aim picks), random, rend, gnaw, shard or heave
    slowWalk    = 350,      -- a freed worm's walk speed, per mille
    slowJump    = 600,      -- a freed worm's jump strength, per mille
    healthCost  = 500,      -- the health a freed worm loses, per mille of its health
}
end)()
-- <<< tuning.lua

-- ---------------------------------------------------------------- constants (part of the content hash)
local INTRO      = 60      -- tour hold ticks before the first worm (50 ticks = 1 s)
local PER        = 175     -- tour hold ticks per cursed worm (3.5 s)
local OUTRO      = 50      -- tour hold ticks after the last worm
local HOLD_CAP   = 3000    -- wum.sim.holdTurn's hard cap (60 s)
local POLL       = 50      -- ticks between reads of the land and RoundTime until both are known (1 s)
local CLK_POLL   = 5       -- ticks between turn-clock reads while a turn is live (0.1 s)
local D_MAX      = 140     -- the largest decrease one poll may debit: CLK_POLL * 20 ms plus 40 ms of slack
local SEND_EVERY = 50      -- ticks between Sandtide.Clock sends while a glass runs
local TEAMS      = 4       -- team slots 0 .. TEAMS - 1

local function info(...) wum.log.info(unpack(arg)) end
local function warn(...) wum.log.warn(unpack(arg)) end

-- ---------------------------------------------------------------- settings (read once, at load; locals)
-- Sanity bounds only: the lobby's own ranges are enforced by Melange's rules core, and a test tuning may go below them
-- (a 20 s glass). A value outside these, or of the wrong type, falls back to tuning.lua's.
local SPEC = {
    { key = "teamClockMs", kind = "int", min = 1000, max = 3600000 },
    { key = "hungry",      kind = "bool" },
    { key = "flagFall",    kind = "bool" },
    { key = "lineHeight",  kind = "int", min = 0, max = 1000 },
    { key = "breakout",    kind = "bool" },
    { key = "technique",   kind = "enum", options = { player = true, random = true, rend = true, gnaw = true,
                                                       shard = true, heave = true } },
    { key = "slowWalk",    kind = "int", min = 100, max = 1000 },   -- worm:moveScale takes 0.1 .. 1
    { key = "slowJump",    kind = "int", min = 100, max = 1000 },
    { key = "healthCost",  kind = "int", min = 0, max = 999 },
}

local function settingOk(spec, v)
    if spec.kind == "bool" then return type(v) == "boolean" end
    if spec.kind == "enum" then return type(v) == "string" and spec.options[v] == true end
    return type(v) == "number" and v == math.floor(v) and v >= spec.min and v <= spec.max
end

-- Returns the settings table, then where it came from ("tuning", or "rules:<hash16>").
local function readSettings()
    local src, from = nil, "tuning"
    if wum.sim.rulesHash then
        local okH, h = pcall(wum.sim.rulesHash)
        if okH and h then
            from = "rules:" .. tostring(h)
            if wum.sim.settings then
                local okS, t = pcall(wum.sim.settings)
                if okS and type(t) == "table" then src = t end
            end
            if not src then warn("sandtide: rules are active but wum.sim.settings() gave no table; tuning.lua is used") end
        end
    end
    local cfg = {}
    for i = 1, table.getn(SPEC) do
        local spec = SPEC[i]
        local v = TUNING[spec.key]
        if not settingOk(spec, v) then
            error("sandtide: tuning.lua: " .. spec.key .. " = " .. tostring(v) .. " is not a valid value")
        end
        if src then
            local r = src[spec.key]
            if settingOk(spec, r) then
                v = r
            else
                warn("sandtide: rules setting", spec.key, "=", tostring(r), "is not usable; tuning.lua's", tostring(v),
                    "is used")
            end
        end
        cfg[spec.key] = v
    end
    return cfg, from
end

local CFG, CFG_FROM = readSettings()
local LINE_FRACTION = CFG.lineHeight / 1000

-- ---------------------------------------------------------------- state (hashed by Wormsign)
local S = wum.sim.storage
S.phase = 0        -- the Line phase: 0 no glass empty, 1 some glass empty, 2 some team cursed
S.line = nil       -- the sand line (world Y), nil until the land bounds are known
S.minY = nil
S.maxY = nil
S.base = nil       -- the line's base: the water level at the time the line is fixed, or minY
S.roundMs = nil    -- RoundTime, read at the first poll that can
S.clk = {}         -- [team] = ms left on that team's glass; nil for a team slot with no worms
S.empty = {}       -- [team] = true once that team's glass is empty
S.cursedBy = {}    -- [team] = worms of that team cursed so far; nil until the team's first strike (0 = spared)
S.cursed = {}      -- every cursed slot, in curse order
S.freed = {}       -- [slot] = {walk = per mille, jump = per mille}: the worm tore its tail off; immune to the sands
S.turnTeam = -1    -- the team whose turn is live (CurrentTeamIndex at sim.turnStarted), -1 between turns
S.lastLeft = nil   -- TurnTimeRemaining at this turn's last read
S.live = -1        -- the last tick at which a poll debited a glass (the turn clock was running)
S.seq = 0          -- curses so far in the match
S.last = nil       -- the latest curse: {slots, hold, tick, per, status, team, seq}
S.style = nil      -- true once the game style is known to be Sandworms, false once it is known to be another
S.styleWarned = false
-- The break-out (section "breaking out" below).
S.brkSeq = 0       -- break-out windows opened so far in the match (the id of the window and of its break-out)
S.win = nil        -- the open window: {id, slot, at = press tick, t0 = opening tick, force = technique (debug)}
S.brk = nil        -- the break-out playing: {id, slot, team, tech, t0, tear, fin, hp0, x, y, z, yaw, torn, hold}
S.brkTurn = false  -- a break-out started in this turn: no curse check at its end, no second one, the glass is not debited
S.fired = false    -- the active worm has used a weapon this turn (Weapon.Fired, or a fire press that stopped the turn clock)
S.firePend = nil   -- tick of a fire press whose outcome is not known yet (see probeFire)
S.turnT0 = 0       -- tick of the turn start (its own Weapon.Selected, the default weapon, is not a pick)
S.pickAt = -1      -- tick of a Weapon.Selected after the turn start (the player picked a weapon this turn), or -1
S.jumpWait = nil   -- {slot, tick} of a JUMP that came while a fire press was being judged
S.debug = TUNING.debug == true   -- a test tuning copy may add `debug = true`: Sandtide.Debug is honoured

-- Per machine, for the log and the client messages only (locals: not hashed).
local clockWarned = nil  -- nil, 1 once RoundTime was unreadable (warned once), 2 once it was read after that
local warnedOnce = {}    -- warning keys already logged
local pollHandle = nil
local clkHandle = nil
local nextSend = 0       -- the tick from which the next running Sandtide.Clock may go out
local sentRun = false    -- a Sandtide.Clock went out at this turn's first debit

local function warnOnce(key, ...)
    if warnedOnce[key] then return end
    warnedOnce[key] = true
    wum.log.warn(unpack(arg))
end

-- A data value as a number, or nil (getData answers nil and a reason; it raises only on a bad argument type).
local function readNumber(id)
    local ok, v = pcall(wum.sim.getData, id)
    if ok and type(v) == "number" then return v end
    return nil
end

local function readTurnLeft()
    local v = readNumber("TurnTimeRemaining")
    if v then return math.floor(v) end
    return nil
end

-- The team index as a team slot (0 .. TEAMS - 1), or nil.
local function readTeam()
    local v = readNumber("CurrentTeamIndex")
    if not v then return nil end
    v = math.floor(v)
    if v < 0 or v >= TEAMS then return nil end
    return v
end

local function readRoundTime()
    if S.roundMs then return true end
    local r = readNumber("RoundTime")
    if not r or r <= 0 then
        if not clockWarned then
            clockWarned = 1
            warn("sandtide: RoundTime cannot be read yet; read again every", POLL, "ticks")
        end
        return false
    end
    S.roundMs = math.floor(r)
    if clockWarned == 1 then
        clockWarned = 2
        info("sandtide: RoundTime can be read now")
    end
    return true
end

-- The rules belong to the Sandworms game style alone. A content mod's sim script runs in every match, so each hook
-- first reads the style (wum.sim.scheme(): the scheme's Name, "FETXT.Scheme.Sandworms" for this mod's scheme). Any
-- other style, or one that cannot be read, keeps the sands quiet. The host's style loads on every machine, so the
-- answer is the same everywhere.
local function sandworms()
    if S.style ~= nil then return S.style end
    local name, why = nil, "no wum.sim.scheme"
    if wum.sim.scheme then name, why = wum.sim.scheme() end
    if type(name) ~= "string" then
        if not S.styleWarned and wum.sim.tick() >= 250 then
            S.styleWarned = true
            warn("sandtide: the game style cannot be read (", why, "); the sands stay quiet")
        end
        return false
    end
    S.style = string.find(name, "Sandworms", 1, true) ~= nil
    if S.style then
        info("sandtide: game style", name, "- the Sandworms rules are on")
    else
        info("sandtide: game style", name, "- not Sandworms, the sands stay quiet")
    end
    return S.style
end

-- Fixes the line once, from the land bounds. Returns true when the line is known.
local function computeLine()
    if S.line then return true end
    local ok, minX, minY, minZ, maxX, maxY, maxZ = pcall(wum.sim.land)
    if not ok or type(minY) ~= "number" or type(maxY) ~= "number" then return false end
    if maxY < minY then minY, maxY = maxY, minY end
    local base = minY
    local water = readNumber("Water.Level")
    if water and water > minY and water < maxY then base = water end
    S.minY = minY
    S.maxY = maxY
    S.base = base
    S.line = base + LINE_FRACTION * (maxY - base)
    info(string.format("sandtide: sand line at Y %.2f (land Y %.2f to %.2f, water %s, base %.2f)", S.line, minY, maxY,
        tostring(water), base))
    return true
end

-- ---------------------------------------------------------------- messages
local function send(name, value)
    local ok, why = wum.sim.sendString(name, value)
    if not ok then warnOnce("send " .. name, "sandtide:", name, "not sent:", why) end
end

local function sendLine()
    if not S.line then return end
    send("Sandtide.Line", string.format("%.2f|%.2f|%.2f|%d|%d|%d", S.line, S.minY, S.maxY, CFG.teamClockMs,
        S.roundMs or 0, S.phase))
end

local function sendClock()
    local c, flags, bit = {}, 0, 1
    for k = 0, TEAMS - 1 do
        c[k + 1] = string.format("%d", S.clk[k] or -1)
        if S.empty[k] then flags = flags + bit end
        if S.cursedBy[k] and S.cursedBy[k] > 0 then flags = flags + bit * 2 end
        bit = bit * 4
    end
    send("Sandtide.Clock", string.format("v1|%d|%s|%d|%d|%d", S.turnTeam, table.concat(c, ","), flags,
        wum.sim.tick(), CFG.teamClockMs))
end

local function sendCurse()
    local c = S.last
    if not c then return end
    send("Sandtide.Curse", c.slots .. "|" .. string.format("%d|%d|%d,%d,%d|", c.hold, c.tick, INTRO, c.per, OUTRO) ..
        c.status .. "|" .. string.format("%d|%d", c.team, c.seq))
end

-- The break-out playing, as its "s" line of Sandtide.Break (see the break-out section); "-" while there is none.
local function breakLine()
    local b = S.brk
    if not b then return "-" end
    return string.format("s,%d,%d,%s,%d,%d,%d,%.1f,%.1f,%.1f,%.3f,%d", b.id, b.slot, b.tech, b.t0, b.tear, b.fin, b.x,
        b.y, b.z, b.yaw, b.hp0)
end

-- Worm slots the core plays (32 on Melange 0.20+, 16 before: no wum.sim.slots).
local function SLOTS() return (wum.sim.slots and wum.sim.slots()) or 16 end

local function sendState()
    local freed = {}
    for slot = 0, SLOTS() - 1 do
        local f = S.freed[slot]
        if f then table.insert(freed, string.format("%d:%d:%d", slot, f.walk or 0, f.jump or 0)) end
    end
    send("Sandtide.State", "freed=" .. table.concat(freed, ",") .. "|cursed=" .. table.concat(S.cursed, ",") ..
        "|brk=" .. breakLine())
end

local function logClocks(running)
    local t = wum.sim.tick()
    for k = 0, TEAMS - 1 do
        if S.clk[k] then
            local r = 0
            if running and k == S.turnTeam then r = 1 end
            info(string.format("sandtide: clock team=%d ms=%d running=%d tick=%d", k, S.clk[k], r, t))
        end
    end
end

-- ---------------------------------------------------------------- the curse
local function isCursed(slot)
    for i = 1, table.getn(S.cursed) do
        if S.cursed[i] == slot then return true end
    end
    return false
end

-- Team k's worms that the sands take now: alive, at rest (state 0 Ambulatory or 6 Passive), feet below the line, not
-- cursed yet and not freed, ordered by position in team, then slot. Returns the list, or nil and a reason.
local function victims(k)
    local list = {}
    local slots, n = wum.sim.worms()
    if type(slots) ~= "table" then return nil, "unavailable" end
    for i = 1, (n or 0) do
        local slot = slots[i]
        local w, why = wum.sim.worm(slot)
        if not w and why == "unavailable" then return nil, "unavailable" end
        if w and w:alive() and not S.freed[slot] and not isCursed(slot) then
            local team, pos = w:team()
            local x, y, z = w:pos()
            if team == k and type(y) == "number" and y < S.line then
                local st = w:state()
                if st ~= 0 and st ~= 6 then
                    -- Any other state at the turn end (1 DetectJump, 2 Ballistic, 3 Sliding, 4 Vaulting, 5 Override:
                    -- rope/jetpack, 7/8 dying or drowning) means the worm is leaving the ground or the ground is leaving
                    -- it, and an anchor would pin it in mid-air for the rest of the match, so the sands spare it this
                    -- time (the state is sim data, the same on every machine; with hungry on it is checked again at the
                    -- team's next turn end).
                    info("sandtide: worm", slot, "is not at rest (state", st, ") below the line; the sands spare it")
                else
                    table.insert(list, { slot = slot, pos = pos or 0, w = w })
                end
            end
        end
    end
    table.sort(list, function(a, b)
        if a.pos ~= b.pos then return a.pos < b.pos end
        return a.slot < b.slot
    end)
    return list
end

local function recordCurse(k, slots, hold, per, status)
    S.seq = S.seq + 1
    S.last = { slots = table.concat(slots, ","), hold = hold, tick = wum.sim.tick(), per = per, status = status,
               team = k, seq = S.seq }
    info(string.format("sandtide: curse team=%d seq=%d slots=%s hold=%d status=%s tick=%d", k, S.seq, S.last.slots,
        hold, status, S.last.tick))
    sendLine()
    sendCurse()
    sendClock()
end

-- Team k's turn has ended with its glass empty: curse its worms below the line.
local function strike(k)
    local first = S.cursedBy[k] == nil
    local list, why = victims(k)
    if not list then
        S.cursedBy[k] = S.cursedBy[k] or 0
        if first then
            warn("sandtide: worms cannot be read (", why, "); the sands curse nobody")
            recordCurse(k, {}, 0, PER, "unavailable")
        end
        return
    end
    local new = {}
    for i = 1, table.getn(list) do
        local ok, err = list[i].w:anchor(true)
        if ok then
            table.insert(S.cursed, list[i].slot)
            table.insert(new, list[i].slot)
        else
            warn("sandtide: worm", list[i].slot, "not anchored:", err)
        end
    end
    local n = table.getn(new)
    S.cursedBy[k] = (S.cursedBy[k] or 0) + n
    if n == 0 then
        if first then recordCurse(k, new, 0, PER, "spared") end
        return
    end
    if S.phase < 2 then S.phase = 2 end
    local per = PER
    if INTRO + n * per + OUTRO > HOLD_CAP then per = math.floor((HOLD_CAP - INTRO - OUTRO) / n) end
    local ticks = INTRO + n * per + OUTRO
    -- Another mod may have armed a longer hold at this turn end (holdTurn sets the remaining ticks): keep the longer.
    local want = ticks
    if wum.sim.turnHold then
        local active, armed = wum.sim.turnHold()
        want = math.max(ticks, active or 0, armed or 0)
    end
    local ok, err = wum.sim.holdTurn(want)
    local status = "ok"
    if not ok then
        status = "nohold"
        ticks = 0
        warn("sandtide: the turn start cannot be held:", err)
    end
    recordCurse(k, new, ticks, per, status)
end

-- ---------------------------------------------------------------- the chess clock
local function empties(k)
    S.empty[k] = true
    info(string.format("sandtide: empty team=%d tick=%d", k, wum.sim.tick()))
    if S.phase < 1 then
        S.phase = 1
        sendLine()
    end
    sendClock()
    if CFG.flagFall then
        if wum.sim.endTurn then
            local ok, why = wum.sim.endTurn()
            if not ok then warn("sandtide: flag fall: the turn could not be ended:", why) end
        else
            warnOnce("flagFall", "sandtide: flagFall needs wum.sim.endTurn (Melange 0.18); the turn plays on")
        end
    end
end

-- One read of the turn clock. final: the read at the turn's end, where the team index may already name the next team
-- (it switches inside the Turn.Ended tick) while the turn clock still holds the ended turn's frozen value.
local function debit(final)
    local k = S.turnTeam
    if k < 0 or not S.clk[k] then return end
    local left = readTurnLeft()
    if not left then return end
    if not final and readTeam() ~= k then
        S.lastLeft = left
        return
    end
    local last = S.lastLeft
    S.lastLeft = left
    if not last then return end
    local d = last - left
    if d <= 0 or d > D_MAX or S.brkTurn then return end
    local c = S.clk[k] - d
    if c < 0 then c = 0 end
    S.clk[k] = c
    local t = wum.sim.tick()
    S.live = t
    if c == 0 and not S.empty[k] then
        empties(k)
        nextSend = t + SEND_EVERY
        sentRun = true
    elseif not sentRun or t >= nextSend then
        sentRun = true
        nextSend = t + SEND_EVERY
        sendClock()
    end
end

local function stopClock()
    if clkHandle and wum.sim.cancel then wum.sim.cancel(clkHandle) end
    clkHandle = nil
end

local function startClock()
    stopClock()
    sentRun = false
    clkHandle = wum.sim.every(CLK_POLL, function() debit(false) end)
end

-- Every team slot that has a worm gets a full glass the first time it is seen.
local function ensureTeams()
    local slots, n = wum.sim.worms()
    if type(slots) ~= "table" then return end
    for i = 1, (n or 0) do
        local w = wum.sim.worm(slots[i])
        if w then
            local team = w:team()
            if type(team) == "number" and team >= 0 and team < TEAMS and S.clk[team] == nil then
                S.clk[team] = CFG.teamClockMs
            end
        end
    end
end

-- ---------------------------------------------------------------- breaking out
-- A cursed worm may tear its tail off on its own turn. The trigger is the JUMP press the anchor swallows (Melange 0.18's
-- sim event sim.anchorInput: the press reaches every machine at the same tick through the replicated input stream).
--   1. Open: a first "jump" of the active cursed worm opens a window of BRK.WINDOW ticks ("a"). Nothing else changes.
--   2. Choose: with technique = "player" the worm's aim pitch at the confirm picks the technique (BAND).
--   3. Confirm: a second "jump" from BRK.MIN to BRK.WINDOW ticks after the first starts the break-out ("s"): the next
--      turn start is held for BRK.HOLD ticks and the turn ends now (wum.sim.endTurn), the way its timer running out does.
--   4. Cancel ("c"): "backflip", the window running out, a shot (the fire press, or Weapon.Fired), the turn end, or the
--      worm no longer standing (state 0 or 6), alive and anchored. A cancelled window spends nothing: the worm may open
--      another one. Once the worm has fired in a turn it cannot break out in that turn. The engine posts Weapon.Fired
--      only once a weapon is done (the Shotgun: after its second shot, and the turn clock runs again between the two),
--      so the fire press itself is looked at: Melange 0.18 raises it as sim.anchorInput "fire" for an anchored worm, for
--      every press, also one that launches nothing (an empty click, a click that accepts a worm in Worm Select). A
--      press counts only in play (the turn clock ran within BRK.LIVE ticks), not in the "Ready?" intro, and only when
--      it was a weapon use: probeFire, BRK.PROBE ticks later, finds the turn clock stopped by the press (a charge, a swing,
--      a launch) or a weapon picked this turn (the Shotgun's first shot leaves the clock running and says nothing until
--      its second shot or the turn's end). An empty click, or a click that accepts a worm in Worm Select with the turn's
--      default weapon in hand, does neither and locks nothing; a JUMP that came meanwhile is handled after the verdict. The sim tells the clients ("f") when the
--      lock is set and ("w") when a second JUMP came before BRK.MIN, so the hint always says what will happen.
-- At t0 + TEAR the worm is freed ("t"): anchor(false), moveScale(slowWalk, slowJump) and its health cut to
-- max(1, floor(hp * (1000 - healthCost) / 1000)) through worm:damage. At t0 + END the hold is released while it is still
-- ours ("e"). A worm that dies or drowns during the break-out aborts it ("x") and the hold is released at once.
-- Every check at both presses (eligible) reads sim state only; the window and the break-out live in storage.
-- CPU worms never break out (decided for 1.1). There is no rule for them: the trigger is a player's JUMP press. The sim
-- cannot tell a CPU team from a human one, so the guard is the game's AI itself: it pressed no JUMP for its nailed worms
-- in the cursed CPU turns played in testing (st-10), so no CPU window opened.
local BRK = {
    WINDOW = 200,  -- ticks the window stays open (4 s)
    MIN    = 25,   -- the confirm must come at least this many ticks after the opening press (no double tap)
    LIVE   = 10,   -- the turn clock must have run within this many ticks (the turn is in play, not intro or retreat)
    HOLD   = 700,  -- the turn-start hold: covers END plus up to 140 ticks of settle before Turn.Ended
    WATCH  = 5,    -- ticks between the open window's checks
    GUARD  = 10,   -- ticks between the playing break-out's checks (the worm died or drowns: abort)
    PROBE  = 16,   -- ticks after a fire press at which its outcome is known: the turn clock stood still for 3 polls
}
-- TEAR: the tick (from t0, the confirm) the tail comes off; END: the tick the cinematic is over. Clients play it over these.
local TECH = {
    rend  = { tear = 330, fin = 560 },
    gnaw  = { tear = 360, fin = 590 },
    shard = { tear = 380, fin = 610 },
    heave = { tear = 300, fin = 540 },
}
local DRAW = { "rend", "gnaw", "shard", "heave" }   -- wum.sim.random(4) -> technique
-- Aim pitch bands (w:aim() pitch in radians, up positive, -1.57 .. 1.57; every turn starts at 0.15, in rend's band):
-- pitch <= -25 deg gnaw, <= +10 deg rend, <= +40 deg heave, above that shard. Literal radians, compared as read.
local BAND = { { -0.4363323, "gnaw" }, { 0.1745329, "rend" }, { 0.6981317, "heave" } }

local winHandle = nil    -- the open window's watch timer (a local: the window itself is S.win)
local guardHandle = nil  -- the playing break-out's watch timer

local function stopTimer(h)
    if h and wum.sim.cancel then wum.sim.cancel(h) end
end

-- A reason as one token for the messages and the log lines (no spaces, commas or bars).
local function token(s)
    return (string.gsub(tostring(s or "?"), "[%s,|]+", "_"))
end

local function brkSend(line) send("Sandtide.Break", line) end

local function cancelWindow(why)
    local win = S.win
    if not win then return end
    S.win = nil
    stopTimer(winHandle)
    winHandle = nil
    local t = wum.sim.tick()
    why = token(why)
    info(string.format("sandtide: break c tick=%d slot=%d id=%d why=%s", t, win.slot, win.id, why))
    brkSend(string.format("c,%d,%d,%s,%d", win.id, win.slot, why, t))
end

-- The worm in `slot` may open or confirm a window now: returns it, or nil and the reason.
local function eligible(slot)
    if not CFG.breakout then return nil, "off" end
    if not sandworms() then return nil, "style" end
    if S.turnTeam < 0 then return nil, "noturn" end
    local active = readNumber("ActiveWormIndex")
    if not active or math.floor(active) ~= slot then return nil, "notactive" end
    if S.freed[slot] then return nil, "freed" end
    if not isCursed(slot) then return nil, "notcursed" end
    if S.brkTurn then return nil, "done" end
    if S.fired then return nil, "fired" end
    local w = wum.sim.worm(slot)
    if not w then return nil, "noworm" end
    if not w:alive() then return nil, "dead" end
    if not w:anchored() then return nil, "unanchored" end
    local st = w:state()
    if st ~= 0 and st ~= 6 then return nil, "state" .. tostring(st) end
    if S.live < 0 or wum.sim.tick() - S.live > BRK.LIVE then return nil, "clock" end
    if wum.sim.turnHold then
        local left, armed = wum.sim.turnHold()
        if (left or 0) ~= 0 or (armed or 0) ~= 0 then return nil, "hold" end
    end
    if not (wum.sim.endTurn and wum.sim.holdTurn and w.damage and w.moveScale) then return nil, "unavailable" end
    return w
end

-- The open window's watch: it runs out, or the worm no longer stands where it was nailed.
local function watchWindow()
    local win = S.win
    if not win then
        stopTimer(winHandle)
        winHandle = nil
        return
    end
    if wum.sim.tick() - win.t0 >= BRK.WINDOW then return cancelWindow("timeout") end
    local w = wum.sim.worm(win.slot)
    if not w or not w:alive() then return cancelWindow("dead") end
    if not w:anchored() then return cancelWindow("unanchored") end
    local st = w:state()
    if st ~= 0 and st ~= 6 then return cancelWindow("state" .. tostring(st)) end
end

local function openWindow(slot, tick, force)
    S.brkSeq = S.brkSeq + 1
    local t = wum.sim.tick()
    S.win = { id = S.brkSeq, slot = slot, at = tick, t0 = t, force = force }
    stopTimer(winHandle)
    winHandle = wum.sim.every(BRK.WATCH, watchWindow)
    info(string.format("sandtide: break a tick=%d slot=%d id=%d", t, slot, S.brkSeq))
    brkSend(string.format("a,%d,%d,%d,%d", S.brkSeq, slot, t, t + BRK.WINDOW))
end

-- The technique: a forced one (Sandtide.Debug), the fixed setting, the aim pitch (player), or the per-mod random stream
-- (random, or player when the aim cannot be read). Returns the technique, how it was chosen and the pitch (or nil).
-- The pitch is read whatever weapon is selected: st-01 measured that the aim keys move it for non-aimed weapons too, so
-- the player always steers the choice.
local function pickTech(w, force)
    if force then return force, "debug", nil end
    local how = CFG.technique
    if TECH[how] then return how, "fixed", nil end
    if how == "player" then
        local ok, pitch = pcall(w.aim, w)
        if ok and type(pitch) == "number" then
            for i = 1, table.getn(BAND) do
                if pitch <= BAND[i][1] then return BAND[i][2], "aim", pitch end
            end
            return "shard", "aim", pitch
        end
    end
    return DRAW[wum.sim.random(4)] or "rend", "random", nil
end

-- The hold is still the one the break-out armed: armed and not yet deferred (BRK.HOLD armed, none active), or deferred
-- at b.hold.since and counting down as ours would. Another mod's hold, or ours re-set by another mod, is left to run.
local function holdIsOwn(b)
    local h = b.hold
    if not h or not wum.sim.turnHold then return false end
    local left, armed = wum.sim.turnHold()
    if not h.since then return left == 0 and armed == BRK.HOLD end
    local want = BRK.HOLD - (wum.sim.tick() - h.since)
    return armed == 0 and left > 0 and math.abs(left - want) <= 2
end

local function releaseOwn(b)
    if holdIsOwn(b) then
        wum.sim.releaseTurn()
    elseif b.hold then
        info("sandtide: the turn-start hold is another mod's now; left to run")
    end
    b.hold = nil
end

local function endBreak()
    stopTimer(guardHandle)
    guardHandle = nil
    S.brk = nil
end

local function abortBreak(why)
    local b = S.brk
    if not b then return end
    releaseOwn(b)
    local t = wum.sim.tick()
    why = token(why)
    info(string.format("sandtide: break x tick=%d slot=%d tech=%s id=%d why=%s", t, b.slot, b.tech, b.id, why))
    brkSend(string.format("x,%d,%d,%s,%d", b.id, b.slot, why, t))
    endBreak()
end

-- The worm is still there to tear free: alive, not dying or drowning. Returns it, or nil and why not.
local function stillThere(b)
    local w = wum.sim.worm(b.slot)
    if not w then return nil, "noworm" end
    local st = w:state()
    if st == 8 then return nil, "drowning" end
    if st == 7 or not w:alive() then return nil, "dead" end
    return w
end

local function guardBreak(id)
    local b = S.brk
    if not b or b.id ~= id then return end
    local w, why = stillThere(b)
    if not w then abortBreak(why) end
end

local function tearNow(id)
    local b = S.brk
    if not b or b.id ~= id then return end
    local w, why = stillThere(b)
    if not w then return abortBreak(why) end
    w:anchor(false)    -- Sandtide's own pin: the slot is in S.cursed
    S.freed[b.slot] = { walk = CFG.slowWalk, jump = CFG.slowJump }
    local okM, mw = pcall(w.moveScale, w, CFG.slowWalk / 1000, CFG.slowJump / 1000)
    if not okM or not mw then warn("sandtide: worm", b.slot, "move scale refused:", tostring(mw)) end
    local hp = w:health()
    local keep = math.floor(hp * (1000 - CFG.healthCost) / 1000)
    if keep < 1 then keep = 1 end
    local hp1 = hp
    if hp - keep > 0 then
        local r, err = w:damage(hp - keep, { show = true })
        if r then hp1 = r else warn("sandtide: worm", b.slot, "damage refused:", tostring(err)) end
    end
    b.torn = true
    local t = wum.sim.tick()
    info(string.format("sandtide: break t tick=%d slot=%d tech=%s id=%d hp=%d->%d", t, b.slot, b.tech, b.id, hp, hp1))
    brkSend(string.format("t,%d,%d,%d,%d", b.id, b.slot, t, hp1))
end

local function finish(id)
    local b = S.brk
    if not b or b.id ~= id then return end
    releaseOwn(b)
    local t = wum.sim.tick()
    info(string.format("sandtide: break e tick=%d slot=%d tech=%s id=%d", t, b.slot, b.tech, b.id))
    brkSend(string.format("e,%d,%d,%d", b.id, b.slot, t))
    endBreak()
end

local function confirm(win, w)
    local tech, how, pitch = pickTech(w, win.force)
    local spec = TECH[tech]
    S.win = nil
    stopTimer(winHandle)
    winHandle = nil
    local t = wum.sim.tick()
    local okH, whyH = wum.sim.holdTurn(BRK.HOLD)
    if not okH then
        local why = token("nohold:" .. tostring(whyH))
        info(string.format("sandtide: break c tick=%d slot=%d id=%d why=%s", t, win.slot, win.id, why))
        return brkSend(string.format("c,%d,%d,%s,%d", win.id, win.slot, why, t))
    end
    local x, y, z = w:pos()
    local b = { id = win.id, slot = win.slot, team = S.turnTeam, tech = tech, t0 = t, tear = spec.tear, fin = spec.fin,
                hp0 = w:health(), x = x or 0, y = y or 0, z = z or 0, yaw = w:yaw() or 0, torn = false, hold = {} }
    local okE, whyE = wum.sim.endTurn()
    if not okE then
        releaseOwn(b)
        local why = token("endturn:" .. tostring(whyE))
        info(string.format("sandtide: break c tick=%d slot=%d id=%d why=%s", t, win.slot, win.id, why))
        return brkSend(string.format("c,%d,%d,%s,%d", win.id, win.slot, why, t))
    end
    S.brk = b
    S.brkTurn = true
    local p = "-"
    if pitch then p = string.format("%.4f", pitch) end
    info(string.format("sandtide: break s tick=%d slot=%d tech=%s id=%d how=%s pitch=%s hp=%d tear=%d end=%d", t,
        b.slot, tech, b.id, how, p, b.hp0, t + spec.tear, t + spec.fin))
    brkSend(breakLine())
    local id = b.id
    wum.sim.after(spec.tear, function() tearNow(id) end)
    wum.sim.after(spec.fin, function() finish(id) end)
    stopTimer(guardHandle)
    guardHandle = wum.sim.every(BRK.GUARD, function() guardBreak(id) end)
end

-- The active worm has used a weapon this turn: no break-out in it. The clients are told so the hint can say it.
local function markFired(slot, why)
    if S.fired then return end
    S.fired = true
    S.firePend = nil
    if isCursed(slot) then
        local t = wum.sim.tick()
        info(string.format("sandtide: break fired tick=%d slot=%d by=%s", t, slot, why))
        brkSend(string.format("f,0,%d,%d", slot, t))
    end
    if S.win then cancelWindow("fired") end
end

local press   -- (defined below)

-- The outcome of a fire press, BRK.PROBE ticks after it (the same tick on every machine). A weapon that is charged,
-- swung or launched stops the turn clock within a few ticks of the press; an empty click or a click that accepts a
-- worm in Worm Select leaves it running, and then S.live (the last poll that saw it fall) is a recent one. The Shotgun's
-- first shot leaves the clock running and Weapon.Fired comes only at its second shot or the turn's end, so a weapon
-- picked this turn (S.pickAt) is taken as a weapon use as well.
local function probeFire(at, slot)
    if S.firePend ~= at then return end
    S.firePend = nil
    local wait = S.jumpWait
    S.jumpWait = nil
    if S.fired or S.turnTeam < 0 then return end
    local running = S.live >= at + BRK.PROBE - CLK_POLL
    if running and S.pickAt < 0 then
        info(string.format("sandtide: break fire press at %d launched nothing slot=%d", at, slot))
        if wait and wait.slot == slot then press(slot, "jump", wait.tick) end
        return
    end
    markFired(slot, running and "pick" or "press")
end

-- One swallowed press of an anchored active worm (sim.anchorInput), or one made by Sandtide.Debug.
function press(slot, input, tick, force)
    if input == "fire" then
        if S.turnTeam < 0 or S.fired or S.firePend or S.live < 0 or wum.sim.tick() - S.live > BRK.LIVE then return end
        local at = wum.sim.tick()
        S.firePend = at
        wum.sim.after(BRK.PROBE, function() probeFire(at, slot) end)
        return
    end
    if input == "backflip" then
        if S.win and S.win.slot == slot then cancelWindow("backflip") end
        return
    end
    if input ~= "jump" then return end
    if S.firePend then
        S.jumpWait = { slot = slot, tick = tick }
        return
    end
    local w, why = eligible(slot)
    if not w then
        if S.win then cancelWindow(why) end
        if isCursed(slot) then info(string.format("sandtide: break refused tick=%d slot=%d why=%s", wum.sim.tick(), slot, why)) end
        return
    end
    local win = S.win
    if win and win.slot == slot and tick - win.at <= BRK.WINDOW then
        if tick - win.at < BRK.MIN then
            info(string.format("sandtide: break early tick=%d slot=%d after=%d", wum.sim.tick(), slot, tick - win.at))
            brkSend(string.format("w,%d,%d,%d", win.id, slot, wum.sim.tick()))
            return
        end
        return confirm(win, w)
    end
    if win then cancelWindow("timeout") end
    openWindow(slot, tick, force)
end

-- Sandtide.Debug, for network tests where key presses cannot be injected: value "<confirmAfter>[,<technique>]". It is
-- a registered mod message, and Melange delivers a mod message to sim handlers only when a sim script sent it, so a
-- test kit's sim sends it at the same tick on every machine. It acts as a JUMP press of the active worm now and a second
-- one confirmAfter ticks later (at least BRK.MIN), through every eligibility check, with the technique forced when named.
-- Ignored unless the installed tuning.lua has `debug = true` (never in a shipped copy).
local function onDebug(name, value)
    if not S.debug then
        warnOnce("debug", "sandtide: Sandtide.Debug ignored: tuning.lua has no debug = true")
        return
    end
    local _, _, n, tech = string.find(tostring(value or ""), "^(%d+),?(%a*)$")
    local after = tonumber(n) or BRK.MIN
    if after < BRK.MIN then after = BRK.MIN end
    if not TECH[tech or ""] then tech = nil end
    local slot = readNumber("ActiveWormIndex")
    if not slot then return end
    slot = math.floor(slot)
    local t = wum.sim.tick()
    info(string.format("sandtide: debug break slot=%d confirm=%d tech=%s tick=%d", slot, t + after, tech or "-", t))
    press(slot, "jump", t, tech)
    wum.sim.after(after, function() press(slot, "jump", t + after, nil) end)
end

-- ---------------------------------------------------------------- hooks
local function stopPolling()
    if pollHandle and wum.sim.cancel then wum.sim.cancel(pollHandle) end
    pollHandle = nil
end

-- Fixes the line early for the clients and reads RoundTime (for their water gauge), then stops.
pollHandle = wum.sim.every(POLL, function()
    if not sandworms() then
        if S.style == false then stopPolling() end
        return
    end
    readRoundTime()
    if not S.line and computeLine() then sendLine() end
    if S.line and S.roundMs then stopPolling() end
end)

-- Late or reloaded clients pick the state up at the next turn start. The curse is for the rest of the match, and an
-- anchor has no owner: another mod that pinned a cursed worm for its own reasons (Kindjal's execution, on the very turn
-- end of a curse) and freed it afterwards freed the curse too. So every alive cursed worm that has not torn free is
-- anchored again here.
wum.events.on("sim.turnStarted", function()
    if not sandworms() then return end
    if S.win then cancelWindow("turnend") end
    S.fired = false
    S.firePend = nil
    S.jumpWait = nil
    S.turnT0 = wum.sim.tick()
    S.pickAt = -1
    S.brkTurn = false
    readRoundTime()
    computeLine()
    ensureTeams()
    for i = 1, table.getn(S.cursed) do
        local slot = S.cursed[i]
        local w = wum.sim.worm(slot)
        if w and not S.freed[slot] and w:alive() and not w:anchored() then w:anchor(true) end
    end
    local k = readTeam()
    if k and S.clk[k] == nil then S.clk[k] = CFG.teamClockMs end
    if k then
        S.turnTeam = k
        S.lastLeft = readTurnLeft()
        startClock()
        info(string.format("sandtide: turn start team=%d tick=%d", k, wum.sim.tick()))
    else
        S.turnTeam = -1
        S.lastLeft = nil
        stopClock()
        warnOnce("team", "sandtide: CurrentTeamIndex cannot be read at a turn start; no glass runs this turn")
    end
    logClocks(true)
    sendLine()
    sendClock()
    sendCurse()
    sendState()
end)

-- The play phase starts: the engine has just set TurnTimeRemaining to TurnTime (from the intro's leftover). Reading it
-- here means the first poll of the play phase debits from TurnTime, so no millisecond of play is lost.
local okHot, hotHandle = pcall(wum.events.on, "Timer.HotSeatTimedOut", function()
    if S.turnTeam >= 0 and clkHandle then S.lastLeft = readTurnLeft() end
end)
if not okHot or not hotHandle then
    warn("sandtide: Timer.HotSeatTimedOut cannot be subscribed; each turn's first poll of play is not debited")
end

wum.events.on("GameLogic.Turn.Ended", function()
    if not sandworms() then return end
    if S.win then cancelWindow("turnend") end
    readRoundTime()
    computeLine()
    local k = S.turnTeam
    -- A turn end with no live turn (a second one swallowed during a hold) changes nothing.
    if k < 0 then return end
    debit(true)
    stopClock()
    S.turnTeam = -1
    S.lastLeft = nil
    info(string.format("sandtide: turn end team=%d tick=%d", k, wum.sim.tick()))
    logClocks(false)
    sendClock()
    if S.empty[k] and S.line and (CFG.hungry or S.cursedBy[k] == nil) then
        -- The break-out's own hold covers this turn end; the team's worms are checked again at its next turn end.
        if S.brkTurn then
            info(string.format("sandtide: no curse check on a break-out turn end team=%d tick=%d", k, wum.sim.tick()))
        else
            strike(k)
        end
    end
end)

wum.events.on("sim.turnHoldEnd", function(name, held)
    info("sandtide: the turn hold ended after", held, "ticks")
end)

-- The turn start is deferred: the break-out's own hold only while it is still BRK.HOLD long (another mod's hold, or
-- ours re-set by another mod, is not ours to release).
wum.events.on("sim.turnHold", function(name, ticks)
    local b = S.brk
    if not (b and b.hold) or b.hold.since then return end
    if ticks == BRK.HOLD then b.hold.since = wum.sim.tick() else b.hold = nil end
end)

local okIn, inHandle = pcall(wum.events.on, "sim.anchorInput", function(name, slot, input, tick)
    if not sandworms() then return end
    press(slot, input, tick, nil)
end)
if not okIn or not inHandle then
    warn("sandtide: sim.anchorInput cannot be subscribed (Melange 0.18 has it); cursed worms cannot break out")
end

local okFired, firedHandle = pcall(wum.events.on, "Weapon.Fired", function()
    if S.turnTeam < 0 then return end
    local a = readNumber("ActiveWormIndex")
    markFired(a and math.floor(a) or -1, "weapon")
end)
if not okFired or not firedHandle then
    warn("sandtide: Weapon.Fired cannot be subscribed; a JUMP press after the shot is refused by the fire press only")
end

-- Weapon.Selected comes at every turn start (the default weapon) and at every pick from the weapon panel.
pcall(wum.events.on, "Weapon.Selected", function()
    if S.turnTeam < 0 then return end
    local t = wum.sim.tick()
    if t > S.turnT0 + 5 then S.pickAt = t end
end)

local okDbg, dbgHandle = pcall(wum.events.on, "Sandtide.Debug", onDebug)
if S.debug and (not okDbg or not dbgHandle) then warn("sandtide: Sandtide.Debug cannot be subscribed") end

sandworms()
info(string.format("sandtide %s sim loaded; settings from %s: teamClockMs=%d hungry=%s flagFall=%s lineHeight=%d " ..
    "breakout=%s technique=%s slowWalk=%d slowJump=%d healthCost=%d", tostring(wum.mod.version), CFG_FROM,
    CFG.teamClockMs, tostring(CFG.hungry), tostring(CFG.flagFall), CFG.lineHeight, tostring(CFG.breakout),
    CFG.technique, CFG.slowWalk, CFG.slowJump, CFG.healthCost))
if S.debug then warn("sandtide: debug = true in tuning.lua: Sandtide.Debug starts break-outs (test copies only)") end
