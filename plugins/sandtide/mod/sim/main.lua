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
-- Log lines (wum.log.info, the same text on every machine; tests parse them, so keep them stable):
--   sandtide: turn start team=<k> tick=<t>            sandtide: turn end team=<k> tick=<t>
--   sandtide: clock team=<k> ms=<left> running=<0|1> tick=<t>
--       one per team in the match, at every turn start (running=1 for the team whose turn it is) and every turn end
--       (running=0), after the turn line
--   sandtide: empty team=<k> tick=<t>
--   sandtide: curse team=<k> seq=<n> slots=<s,..> hold=<ticks> status=<status> tick=<t>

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
    { key = "slowWalk",    kind = "int", min = 1, max = 1000 },
    { key = "slowJump",    kind = "int", min = 1, max = 1000 },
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

-- The break-out (st-10) puts its active line here; "-" while there is none.
local function breakLine()
    return "-"
end

local function sendState()
    local freed = {}
    for slot = 0, 15 do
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
    if d <= 0 or d > D_MAX or S.brk then return end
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
    if S.empty[k] and S.line and (CFG.hungry or S.cursedBy[k] == nil) then strike(k) end
end)

wum.events.on("sim.turnHoldEnd", function(name, held)
    info("sandtide: the tour hold ended after", held, "ticks")
end)

sandworms()
info(string.format("sandtide %s sim loaded; settings from %s: teamClockMs=%d hungry=%s flagFall=%s lineHeight=%d " ..
    "breakout=%s technique=%s slowWalk=%d slowJump=%d healthCost=%d", tostring(wum.mod.version), CFG_FROM,
    CFG.teamClockMs, tostring(CFG.hungry), tostring(CFG.flagFall), CFG.lineHeight, tostring(CFG.breakout),
    CFG.technique, CFG.slowWalk, CFG.slowJump, CFG.healthCost))
