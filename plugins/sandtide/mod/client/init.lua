-- Sandtide petrify driver: feeds the sandtide/petrify post-FX (mod/postfx/petrify) from the client.
--
-- Melange's client VM has no require or dofile, so this file is ONE statement, `local Petrify = (function() ... end)()`,
-- meant to be pasted (or concatenated by a build step) into client/init.lua above the code that uses it. It defines no
-- other top-level local (init.lua's main chunk may hold at most 200) and subscribes to nothing unless Petrify.install is
-- called.
--
-- API (slot is the worm slot 0..15, as wum.game.worms() and wum.sim.worm() number them; a 32-worm core's slots 16..31
-- are refused: setWorm returns false, so those worms get no sand coat):
--   Petrify.setWorm(slot, level[, seed[, dissolve[, linger]]])
--       level    0..1, how far the cast has crept from the tail up to the waist (0 clears the slot). The caller animates it
--                (the creep over the tour) and holds it at 1 for the rest of the match.
--       seed     any number; picks the worm's own grain, cracks, quartz and the shape of its front. Default: the slot.
--                Use the same seed on every frame (the match's curse order or the slot is fine).
--       dissolve 0..1, how much of the cast has washed away under water (0 whole, 1 gone). Default 0.
--       linger   an os.clock() deadline: until then the cast is drawn even when the game reports the worm dead (the
--                drowning worm, whose cast washes off as it goes under). Default nil.
--       Values are clamped, and sent in steps of 1/256. The worm's position is read from wum.game.worms() by frame().
--   Petrify.frame()       call once per frame (wum.timers.every(0, ...) or a draw callback). Reads the worms, smooths their
--                         positions, sends what changed, and switches the pass on only while a cast worm is alive and near the
--                         screen. Also warms the shader up (a few frames on, nothing to draw) at the first frame of a match, so
--                         its compile does not hitch at the strike.
--   Petrify.setStrength(s) 0..1 overall opacity (the FX intensity setting). Default 1. 0 switches the pass off.
--   Petrify.hearSkin(p)   handler for the event mod.sunstone.skin (Sunstone's Worm skin tones and marks).
--   Petrify.reset()       clears every slot and switches the pass off (match start and end, mod reload).
--   Petrify.install(on)   optional: subscribes reset to melange.match.start/end, hearSkin to mod.sunstone.skin and a re-probe to
--                         melange.mods.changed. `on` is the subscribe function to use (default wum.events.on).
--   Petrify.get(slot)     -> level, seed, dissolve (debugging); Petrify.ID = "sandtide/petrify".
--
-- Composition: the pass is PostWorld order 55, after Bloodsand (51 to 53) and Kindjal's acid (54), before Sunstone (100, 300).
-- Sunstone is found through wum.postfx.list every 5 s (any enabled sunstone/ effect), and compat eases to it over 0.3 s, as
-- in Kindjal. Every value goes through wum.postfx.setTransient (not saved, not logged), and only when it changed.
local Petrify = (function()
    local M = { ID = "sandtide/petrify" }
    local SLOTS, CENTRE_Y = 16, 12
    local abs, exp, floor, min, max = math.abs, math.exp, math.floor, math.min, math.max
    local hasFx = wum.postfx and wum.postfx.setTransient and wum.postfx.enable and true or false

    -- Per slot: lv, sd, dz (wanted), x, y, z (smoothed feet), alive, seen (frame number).
    local W = {}
    local F = { n = 0, cache = {}, enabled = nil, strength = 1, last = nil, warm = 0, warmed = false, inMatch = false,
                visAt = -100, visLast = -100 }
    local C = { sunstone = false, k = 0, primed = false, nextAt = 0, tone = {}, sunskin = 0 }
    local WN, LN, SN, DN, TN = {}, {}, {}, {}, {}
    for i = 0, SLOTS - 1 do WN[i] = "worm" .. i end
    for k = 0, 3 do LN[k], SN[k], DN[k], TN[k] = "level" .. k, "seed" .. k, "dissolve" .. k, "tone" .. k end

    local function q(v) return floor(v * 256 + 0.5) / 256 end
    local function clamp01(v)
        v = tonumber(v) or 0
        if v ~= v then return 0 end
        return v < 0 and 0 or (v > 1 and 1 or v)
    end

    -- Sends a value when it differs from the last one the effect took (Melange returns false for an unknown effect, and
    -- the cache only changes once a send succeeded, so a failed one is tried again).
    local function send(name, a, b, c, d)
        if not hasFx then return false end
        local old = F.cache[name]
        if old and old[1] == a and old[2] == b and old[3] == c and old[4] == d then return false end
        local ok, res
        if d ~= nil then ok, res = pcall(wum.postfx.setTransient, M.ID, name, a, b, c, d)
        elseif c ~= nil then ok, res = pcall(wum.postfx.setTransient, M.ID, name, a, b, c)
        else ok, res = pcall(wum.postfx.setTransient, M.ID, name, a) end
        if not ok or res == false then return false end
        F.cache[name] = { a, b, c, d }
        return true
    end

    local function enable(on)
        if F.warm > 0 then on = true end
        if not hasFx or F.enabled == on then return end
        local ok, res = pcall(wum.postfx.enable, M.ID, on)
        if ok and res ~= false then F.enabled = on end
    end

    function M.setWorm(slot, level, seed, dissolve, linger)
        slot = tonumber(slot)
        if not slot or slot ~= floor(slot) or slot < 0 or slot >= SLOTS then return false end
        local lv = q(clamp01(level))
        if lv <= 0 then
            W[slot] = nil
            return true
        end
        local s = W[slot]
        if not s then
            s = {}
            W[slot] = s
        end
        local sd = tonumber(seed) or slot
        if sd ~= sd or abs(sd) > 1e6 then sd = slot end
        s.lv, s.sd, s.dz = lv, floor(sd * 64 + 0.5) / 64 % 1024, q(clamp01(dissolve))
        s.linger = tonumber(linger)
        return true
    end

    function M.get(slot)
        local s = W[tonumber(slot) or -1]
        if not s then return 0, nil, 0 end
        return s.lv, s.sd, s.dz
    end

    function M.setStrength(v) F.strength = q(clamp01(v)) end

    -- Sends every value again on the next frame (after the effect was reloaded, which resets its parameters).
    function M.resend() F.cache = {}; F.enabled = nil end

    function M.hearSkin(p)
        local t, mode = {}, 0
        if type(p) == "table" then
            if p.on == true and type(p.lum) == "table" then
                for i = 1, SLOTS do
                    local v = tonumber(p.lum[i])
                    t[i] = (v and v > 0.02 and v < 4) and q(v) or 1
                end
            end
            if p.marks == true then mode = (p.on == true or p.hair == true) and 2 or 1 end
        end
        C.tone, C.sunskin = t, mode
    end

    local function probe()
        C.nextAt = os.clock() + 5
        if not (wum.postfx and wum.postfx.list) then return end
        local ok, list = pcall(wum.postfx.list)
        if not ok or type(list) ~= "table" then return end
        local ss = false
        for i = 1, #list do
            local e = list[i]
            if type(e) == "table" and type(e.id) == "string" and e.failed ~= true and e.enabled == true
               and string.sub(e.id, 1, 9) == "sunstone/" then ss = true end
        end
        C.sunstone = ss
        if not C.primed then
            C.primed, C.k = true, ss and 1 or 0
        end
    end

    function M.reprobe() C.nextAt = 0; M.hearSkin(nil) end

    function M.reset()
        for k in pairs(W) do W[k] = nil end
        F.cache = {}
        enable(false)
    end

    -- The smoothed feet position: the game reports a position per sim tick (50 per second), so it is eased toward the report
    -- (time constant 1/12 s) and a jump of more than 40 units (a teleport, a respawn) is followed at once.
    local function follow(s, x, y, z, dt)
        if not s.x then
            s.x, s.y, s.z = x, y, z
            return
        end
        local dx, dy, dz = x - s.x, y - s.y, z - s.z
        if dx * dx + dy * dy + dz * dz > 1600 then
            s.x, s.y, s.z = x, y, z
            return
        end
        local k = 1 - exp(-max(dt, 0) * 12)
        s.x, s.y, s.z = s.x + dx * k, s.y + dy * k, s.z + dz * k
    end

    local function inView()
        if not (wum.render and wum.render.worldToScreen and wum.render.windowSize) then return true end
        local now = os.clock()
        if now - F.visAt >= 0.25 then
            F.visAt = now
            local okw, w, h = pcall(wum.render.windowSize)
            if not okw or type(w) ~= "number" or type(h) ~= "number" or w <= 0 or h <= 0 then return true end
            local m = 0.5 * h
            for _, s in pairs(W) do
                if s.alive and s.x then
                    local ok, sx, sy = pcall(wum.render.worldToScreen, { x = s.x, y = s.y + CENTRE_Y, z = s.z })
                    if not ok or (type(sx) == "number" and type(sy) == "number" and sx > -m and sx < w + m and sy > -m and sy < h + m) then
                        F.visLast = now
                        break
                    end
                end
            end
        end
        return now - F.visLast < 2
    end

    function M.frame()
        local now = os.clock()
        local dt = F.last and min(now - F.last, 0.25) or 0
        F.last = now
        local okm, inMatch = pcall(wum.game.inMatch)
        inMatch = okm and inMatch == true
        if not inMatch then
            if F.inMatch then M.reset() end
            F.inMatch, F.warmed = false, false
            enable(false)
            return
        end
        F.inMatch = true
        if not F.warmed then
            F.warmed, F.warm = true, 6
        elseif F.warm > 0 then
            F.warm = F.warm - 1
        end
        if os.clock() >= C.nextAt then probe() end
        if C.primed then
            local target = C.sunstone and 1 or 0
            if C.k < target then C.k = min(target, C.k + dt / 0.3) elseif C.k > target then C.k = max(target, C.k - dt / 0.3) end
        end

        F.n = F.n + 1
        local any = false
        if next(W) then
            local ok, worms = pcall(wum.game.worms)
            if ok and type(worms) == "table" then
                for i = 1, #worms do
                    local w = worms[i]
                    local slot = type(w) == "table" and tonumber(w.slot)
                    local s = slot and W[slot]
                    local p = s and w.pos
                    if type(p) == "table" then
                        local x, y, z = tonumber(p.x or p[1]), tonumber(p.y or p[2]), tonumber(p.z or p[3])
                        if x and y and z then
                            follow(s, x, y, z, dt)
                            s.alive, s.seen = w.alive == true or (s.linger ~= nil and now < s.linger), F.n
                        end
                    end
                end
            end
            for _, s in pairs(W) do
                if s.seen ~= F.n then s.alive = false end
                if s.alive then any = true end
            end
        end

        -- Worm centres and the packed groups. A slot that is free or not alive gets level 0 (and its centre 0,0,0).
        for k = 0, 3 do
            local l, sd, dz = {}, {}, {}
            for i = 0, 3 do
                local slot = 4 * k + i
                local s = W[slot]
                if s and s.alive and s.x then
                    send(WN[slot], s.x, s.y + CENTRE_Y, s.z)
                    l[i + 1], sd[i + 1], dz[i + 1] = s.lv, s.sd, s.dz
                else
                    send(WN[slot], 0, 0, 0)
                    l[i + 1], sd[i + 1], dz[i + 1] = 0, 0, 0
                end
            end
            send(LN[k], l[1], l[2], l[3], l[4])
            send(SN[k], sd[1], sd[2], sd[3], sd[4])
            send(DN[k], dz[1], dz[2], dz[3], dz[4])
        end
        local t = C.tone
        for k = 0, 3 do send(TN[k], t[4 * k + 1] or 1, t[4 * k + 2] or 1, t[4 * k + 3] or 1, t[4 * k + 4] or 1) end
        send("sunskin", C.sunskin)
        send("compat", q(C.k))
        send("strength", F.strength)
        enable(any and F.strength > 0 and inView())
    end

    function M.install(on)
        on = on or (wum.events and wum.events.on)
        if type(on) ~= "function" then return false end
        pcall(on, "melange.match.start", function() M.reset(); C.nextAt = 0 end)
        pcall(on, "melange.match.end", function() M.reset() end)
        pcall(on, "mod.sunstone.skin", function(p) M.hearSkin(p) end)
        pcall(on, "melange.mods.changed", function() M.reprobe() end)
        return true
    end

    return M
end)()

-- =====================================================================================================================
-- Sandtide client (Lua 5.4). Everything below the petrify driver above:
--   1. utilities, settings, textures, audio
--   2. the sim's messages (Sandtide.Line, Sandtide.Curse) and the turn-start hold events
--   3. the hourglass HUD (bottom centre): sand, stream, cracks, glow, ticks, the shatter, the water drop
--   4. the sand line: a haze sheet at the line height, a glowing ribbon where it meets the land, drifting grains
--   5. the cursed worms: petrify level, mound mesh, dissolve under water, crumble on death
--   6. the director: the camera tour of the cursed worms inside the sim's hold, captions, letterbox, shake
-- The sim (mod/sim/main.lua) decides everything that matters; this file only shows it. Nothing here feeds back.
-- =====================================================================================================================

if not (wum and wum.draw and wum.draw.on and wum.game and wum.events and wum.timers) then return end

local U = {}          -- utilities
local CFG = { tour = true, fx = "dramatic", scale = 1, vol = 0.6, at = -1, blood = 1,
              fxk = { shake = 1, parts = 1, petrify = 1 } }
local TX = { cache = {}, fail = {} }
local AU = { h = {}, fail = {}, loops = {}, ok = nil }
-- Worm slots the core plays (32 on Melange 0.20+, 16 before: no wum.game.slots).
local function GSLOTS() return (wum.game.slots and wum.game.slots()) or 16 end

local G = { inMatch = false, w = nil, byslot = {}, tick = 0, m = nil, now = 0, dt = 0, last = nil, frame = 0,
            sw = 1920, sh = 1080, cam = nil, gcam = nil }
local L = { have = false }   -- Sandtide.Line
local C = nil                -- Sandtide.Curse, the current match's
local HOLD = nil             -- melange.turnHold of this match
local HG = {}                -- hourglass state
local LN = {}                -- sand line state
local CU = { w = {} }        -- cursed worms by slot
local PT = {}                -- particles
local DIR = {}               -- director
local BAN = {}               -- banners
local BRK = {}               -- breaking out (section 7)
local TM = {}                -- team clocks (Sandtide.Clock / State)
local PL = {}                -- team pills
local WG = {}                -- water gauge
local HN = {}                -- break-out hints

-------------------------------------------------------------------------------------------------------------- 1.
local abs, floor, ceil, min, max, sin, cos, sqrt, exp, pi =
    math.abs, math.floor, math.ceil, math.min, math.max, math.sin, math.cos, math.sqrt, math.exp, math.pi

function U.log(...) if wum.log and wum.log.info then pcall(wum.log.info, ...) end end
function U.warn(...) if wum.log and wum.log.warn then pcall(wum.log.warn, ...) end end
function U.clamp(v, a, b) if v < a then return a elseif v > b then return b end return v end
function U.sat(v) if v ~= v then return 0 end return v < 0 and 0 or (v > 1 and 1 or v) end
function U.lerp(a, b, t) return a + (b - a) * t end
function U.smooth(t) t = U.sat(t); return t * t * (3 - 2 * t) end
function U.smoother(t) t = U.sat(t); return t * t * t * (t * (t * 6 - 15) + 10) end
function U.outCubic(t) t = 1 - U.sat(t); return 1 - t * t * t end
function U.outBack(t)
    t = U.sat(t)
    local c1 = 1.9
    local u = t - 1
    return 1 + (c1 + 1) * u * u * u + c1 * u * u
end
function U.col(rgb, a) return rgb * 256 + floor(U.sat(a) * 255 + 0.5) end
function U.hash(n) local s = sin(n * 12.9898 + 78.233) * 43758.5453; return s - floor(s) end
function U.rand(a, b) return a + (b - a) * math.random() end
function U.vx(v) if type(v) ~= "table" then return nil end return tonumber(v.x or v[1]), tonumber(v.y or v[2]), tonumber(v.z or v[3]) end
function U.mmss(ms)
    local s = ceil(max(ms, 0) / 1000)
    s = math.tointeger(s) or floor(s)
    return string.format("%d:%02d", s // 60, s % 60)
end

-- One error counter per piece (the Kanly pattern): three errors and that piece stops for the session.
local FAULT = {}
function U.guard(name, fn)
    FAULT[name] = FAULT[name] or { n = 0, off = false }
    local f = FAULT[name]
    return function(...)
        if f.off then return end
        local ok, err = pcall(fn, ...)
        if not ok then
            f.n = f.n + 1
            U.warn("sandtide: " .. name .. " error " .. f.n .. ": " .. tostring(err))
            -- A loop must never outlive the code that would stop it: any error stops them (the owner restarts its
            -- own on the next good frame, if it still wants it).
            pcall(AU.stopLoops)
            if f.n >= 3 then
                f.off = true
                U.warn("sandtide: " .. name .. " disabled after 3 errors")
                if name == "director" or name == "update" then pcall(DIR.abort, "fault") end
            end
        end
    end
end

function CFG.refresh()
    if G.now - CFG.at < 1 then return end
    CFG.at = G.now
    if not (wum.config and wum.config.get) then return end
    local function get(k, d)
        local ok, v = pcall(wum.config.get, k)
        if ok and v ~= nil then return v end
        return d
    end
    CFG.tour = get("cameraTour", true) ~= false
    CFG.fx = tostring(get("fx", "dramatic"))
    CFG.scale = U.clamp(tonumber(get("hourglassScale", 1)) or 1, 0.5, 2)
    -- "Sound volume", 0 to 100 (default 60): scales the whole mix (AU.MIX).
    CFG.vol = U.clamp(tonumber(get("volume", 60)) or 60, 0, 100) / 100
    -- "Blood": how much of a tail tear's gore Bloodsand is asked for (off 0, light 0.6, heavy 1, absurd 1.6).
    CFG.blood = ({ off = 0, light = 0.6, heavy = 1, absurd = 1.6 })[tostring(get("blood", "heavy"))] or 1
    local k = CFG.fxk
    if CFG.fx == "subtle" then k.shake, k.parts, k.petrify = 0.25, 0.4, 0.85
    elseif CFG.fx == "full" then k.shake, k.parts, k.petrify = 0.65, 0.75, 1
    else k.shake, k.parts, k.petrify = 1, 1, 1 end
    Petrify.setStrength(k.petrify)
end

function TX.get(name, opts)
    local t = TX.cache[name]
    if t then return t end
    if TX.fail[name] then return nil end
    local ok, id
    if opts then ok, id = pcall(wum.draw.texture, "textures/" .. name .. ".png", opts)
    else ok, id = pcall(wum.draw.texture, "textures/" .. name .. ".png") end
    if ok and id then
        TX.cache[name] = id
        return id
    end
    TX.fail[name] = true
    U.warn("sandtide: texture " .. name .. " did not load: " .. tostring(id))
    return nil
end

-- The HUD's display face (mod/fonts/display.*: "Sandtide Display", baked by tools/make_font.py; white glyphs with a black
-- outline, the hudText colour tints the fill). Loaded once; without it (the files missing) the built-in face is used.
function TX.font()
    if TX.fontId ~= nil then return TX.fontId or nil end
    TX.fontId = false
    if wum.draw.font then
        local ok, id, why = pcall(wum.draw.font, "fonts/display.png", "fonts/display.json")
        if ok and id then TX.fontId = id
        else U.warn("sandtide: the display font did not load: " .. tostring(ok and why or id)) end
    end
    return TX.fontId or nil
end
-- The width of `str` drawn by HG.text at `size`.
function TX.textW(str, size)
    local f = TX.font()
    if f and wum.draw.textSize then
        local ok, w = pcall(wum.draw.textSize, str, size, { font = f })
        if ok and type(w) == "number" then return w end
    end
    return #str * size * 0.52
end

-- Audio. wum.audio has no volume control on a playing voice, so a loop is started and stopped whole. The rules:
--   * Loops play only under the curse: the tour's drone and wind (the director), and a faint pour in the last 10 s
--     of the hourglass. Each has one key, so it never plays twice; each carries a deadline and an owner check, and
--     AU.sweep (every frame, outside the guarded pieces) stops it once the deadline passes or the owner says so,
--     the match is over, the volume is 0 or a guarded piece faulted.
--   * Everything else is a one-shot, and no sound plays more than AU.CAP[name] times in any second.
--   * Every volume is the mix table's (MIX) times the "Sound volume" setting (0 to 100, default 60).
AU.MIX = {
    glass_crack = 0.35, glass_shatter = 0.45, tick = 0.16, tock = 0.16, sand_pour_loop = 0.12,
    rumble = 0.4, drone_loop = 0.3, wind_loop = 0.2, sand_grind = 0.4, dust_burst = 0.3, crunch = 0.45,
    -- the break-out's (section 7): stone splitting, the worm straining, teeth, the glass shard, the tail coming off, sand
    -- running from the stump
    stone_crack = 0.4, strain = 0.4, gnaw = 0.4, glass_saw = 0.3, tear = 0.5, sand_trickle_loop = 0.12,
}
AU.CAP = { glass_crack = 3, glass_shatter = 1, tick = 2, tock = 2, rumble = 1, sand_grind = 3, dust_burst = 3,
           crunch = 3, stone_crack = 3, strain = 2, gnaw = 2, glass_saw = 2, tear = 1 }
AU.recent = {}

function AU.ready()
    if AU.ok ~= nil then return AU.ok end
    AU.ok = false
    if wum.audio and wum.audio.ready and wum.audio.load and wum.audio.play then
        local ok, r = pcall(wum.audio.ready)
        AU.ok = ok and r == true
    end
    return AU.ok
end
function AU.handle(name)
    local h = AU.h[name]
    if h or AU.fail[name] then return h end
    local ok, got = pcall(wum.audio.load, "sounds/sdt_" .. name .. ".wav")
    if ok and got then AU.h[name] = got; return got end
    AU.fail[name] = true
    U.warn("sandtide: sound " .. name .. " did not load: " .. tostring(got))
    return nil
end
-- The per-sound cap: true when `name` has played fewer than its cap in the last second (and counts this play).
function AU.allow(name)
    local cap = AU.CAP[name] or 3
    local r = AU.recent[name]
    if not r then r = {}; AU.recent[name] = r end
    local n = 0
    for i = #r, 1, -1 do
        if G.now - r[i] >= 1 then table.remove(r, i) else n = n + 1 end
    end
    if n >= cap then return false end
    r[#r + 1] = G.now
    return true
end
-- `gain` scales the sound's MIX level (default 1, so a call says only how it differs from its usual level).
function AU.voice(name, gain, pitch, pos, loop)
    if CFG.vol <= 0 or not AU.ready() then return nil end
    local h = AU.handle(name)
    if not h then return nil end
    local o = { volume = U.clamp((AU.MIX[name] or 0.3) * (gain or 1) * CFG.vol, 0, 1), pitch = pitch or 1 }
    if pos then o.pos = pos end
    if loop then o.loop = true end
    local ok, v = pcall(wum.audio.play, h, o)
    if ok and type(v) == "number" then return v end
    return nil
end
function AU.play(name, gain, pitch, pos)
    if not AU.allow(name) then return nil end
    return AU.voice(name, gain, pitch, pos, false)
end
-- Starts the loop `key` unless it already plays (or was refused: no retry until it is stopped). It stops by itself
-- after `maxSec`, or as soon as `owner()` returns false.
function AU.loop(key, name, gain, pitch, maxSec, owner)
    if AU.loops[key] then return end
    local v = AU.voice(name, gain, pitch, nil, true)
    AU.loops[key] = { v = v, name = name, untilT = G.now + (maxSec or 10), owner = owner }
    if v then U.log(string.format("sandtide: sound loop %s on (%s, at most %.1f s)", key, name, maxSec or 10)) end
end
function AU.stop(key)
    local l = AU.loops[key]
    if not l then return end
    if l.v and wum.audio and wum.audio.stop then pcall(wum.audio.stop, l.v) end
    AU.loops[key] = nil
    U.log("sandtide: sound loop " .. tostring(key) .. " off")
end
function AU.stopLoops()
    for k in pairs(AU.loops) do AU.stop(k) end
end
-- Everything this mod plays, loops and one-shots (the match end, a menu, a reset).
function AU.stopAll()
    AU.stopLoops()
    if wum.audio and wum.audio.stopAll then pcall(wum.audio.stopAll) end
end
-- Every frame, before the guarded pieces run: no loop outlives its deadline, its owner, the match or a fault.
function AU.sweep()
    if next(AU.loops) == nil then return end
    local fault = (FAULT.update and FAULT.update.off) or (FAULT.director and FAULT.director.off)
    if fault or not G.inMatch or CFG.vol <= 0 then AU.stopLoops(); return end
    for k, l in pairs(AU.loops) do
        local keep = G.now < l.untilT
        if keep and l.owner then
            local ok, r = pcall(l.owner)
            keep = ok and r == true
        end
        if not keep then AU.stop(k) end
    end
end

-------------------------------------------------------------------------------------------------------------- 2.
function U.split(s, sep)
    local out, i = {}, 1
    while true do
        local j = string.find(s, sep, i, true)
        if not j then out[#out + 1] = string.sub(s, i); return out end
        out[#out + 1] = string.sub(s, i, j - 1)
        i = j + 1
    end
end

local MSG = {}
function MSG.line(p)
    local f = U.split(tostring(p and p.value or ""), "|")
    local line, minY, maxY = tonumber(f[1]), tonumber(f[2]), tonumber(f[3])
    if not line then return end
    local first = not L.have
    L.have, L.line, L.minY, L.maxY = true, line, minY or line, maxY or line
    -- Field 4 is the team's full glass (teamClockMs); phase: 0 none empty, 1 some empty, 2 some cursed.
    L.strikeMs, L.roundMs, L.phase = tonumber(f[4]) or 180000, tonumber(f[5]) or 300000, tonumber(f[6]) or 0
    if first then
        U.log(string.format("sandtide: sand line at %.2f (land %.2f..%.2f), team clock %.0f ms", line, L.minY, L.maxY,
            L.strikeMs))
        LN.reset()
    end
end

function MSG.curse(p)
    local f = U.split(tostring(p and p.value or ""), "|")
    local slots = {}
    if f[1] and f[1] ~= "" then
        for _, s in ipairs(U.split(f[1], ",")) do
            local n = math.tointeger(tonumber(s))
            if n and n >= 0 and n < GSLOTS() then slots[#slots + 1] = n end
        end
    end
    local t = U.split(f[4] or "", ",")
    local c = { slots = slots, holdTicks = tonumber(f[2]) or 0, tick = tonumber(f[3]) or -1,
                intro = tonumber(t[1]) or 60, per = tonumber(t[2]) or 175, outro = tonumber(t[3]) or 50,
                status = f[5] or "", at = G.now, team = math.tointeger(tonumber(f[6])), seq = math.tointeger(tonumber(f[7])) }
    -- The latest curse is re-sent at every turn start: a curse is new once, by its seq (a sim without one: its tick).
    if c.seq then
        if TM.seen[c.seq] then return end
        TM.seen[c.seq] = true
    elseif C and C.tick == c.tick then
        return
    end
    C = c
    -- "Live" when the message arrives within a few seconds of the curse; a later copy (a reload, a late client) means
    -- the final state with no show.
    local live = G.tick > 0 and G.tick - c.tick < 150
    c.again = c.team ~= nil and TM.beaten[c.team] == true    -- the team's glass was already broken: a hungry curse
    if c.team then TM.beaten[c.team] = true end
    if c.team and #slots > 0 then TM.struck[c.team] = true end   -- worms were cursed (not spared)
    for _, slot in ipairs(slots) do TM.cursed[slot] = true end
    U.log(string.format("sandtide: curse at tick %.0f (now %.0f), team %s seq %s, %d worms, hold %.0f, %s, %s", c.tick, G.tick,
        tostring(c.team), tostring(c.seq), #slots, c.holdTicks, c.status, live and "live" or "late"))
    CU.begin(c, live)
    HG.strike(live, c.team, c.again)
    DIR.curse(c, live)
end

function MSG.hold(p)
    if type(p) ~= "table" then return end
    HOLD = { ticks = tonumber(p.ticks) or 0, tick = tonumber(p.tick) or 0, at = G.now, gtick = G.tick }
    U.log(string.format("sandtide: turn hold %.0f ticks at tick %.0f (client tick %.0f)", HOLD.ticks, HOLD.tick, G.tick))
    DIR.hold(HOLD)
end

function MSG.holdEnd(p)
    U.log("sandtide: turn hold ended after " .. tostring(p and p.ticks))
    DIR.holdEnd()
end

-------------------------------------------------------------------------------------------------------------- 3.
-- The hourglass. The art is a 256 x 384 canvas (tools/hud_layout.json) drawn at 128 x 192 HUD px at 1080p and size 1.
local R = {
    full = { 0, 0, 256, 384 }, top = { 48, 48, 208, 196 }, stream = { 112, 176, 144, 340 }, bot = { 48, 188, 208, 336 },
    shatter = { -64, -64, 320, 448 }, spill = { 16, 280, 240, 340 }, drop = { 80, 128, 176, 256 },
    plate = { 16, 384, 240, 456 },
}
local HGN = { top = {}, bot = {}, stream = {}, crack = {}, shatter = {}, drop = {} }
for i = 0, 15 do HGN.top[i] = string.format("hud/hg_sand_top_%02d", i); HGN.bot[i] = string.format("hud/hg_sand_bot_%02d", i) end
for i = 0, 5 do HGN.stream[i] = "hud/hg_stream_" .. i end
for i = 1, 3 do HGN.crack[i] = "hud/hg_crack_" .. i end
for i = 0, 11 do HGN.shatter[i] = string.format("hud/hg_shatter_%02d", i) end
for i = 0, 8 do HGN.drop[i] = string.format("hud/hg_drop_%02d", i) end

local COLS = {
    bone = 0xF4E2BC, amber = 0xFFB050, ember = 0xFF6A2A, red = 0xFF3B2E, water = 0x8FD4FF, deep = 0x5AA8FF,
    sand = 0xE8C890, white = 0xFFFFFF, black = 0x000000, shadow = 0x1A0E06,
    team = { [0] = 0xFF5A4A, 0x5AA0FF, 0x6BE06B, 0xFFD94A },
}

function HG.reset()
    HG.state = "hidden"      -- hidden, run, empty, shatter, water, flood
    HG.crack, HG.lastSec, HG.shAt, HG.jolt, HG.flash = 0, nil, nil, 0, 0
    HG.strikeElapsed, HG.flooded, HG.pourOn, HG.windOn, HG.alpha, HG.tour = nil, false, false, false, 0, 0
    HG.lastLeft, HG.running, HG.runAt = nil, false, -10
    HG.ts, HG.tsAt, HG.intro, HG.overlay, HG.groupsAt = nil, -100, false, false, -1
    HG.turnRan, HG.tl = true, nil
    HG.introK, HG.broke, HG.crack2, HG.shards = 0, false, false, {}
    HG.frac, HG.xf, HG.prevK, HG.team, HG.full, HG.beatTeam, HG.beatRgb, WG.flood = nil, nil, nil, 0, 180000, nil, nil, false
end

-- What the game itself shows over the bottom centre, so the hourglass steps aside for it:
--   overlay: the weapon panel or the pause menu (the game's input groups are then "Menu" alone: measured in game, the
--            panel and the pause menu both leave only Menu; a human turn has Menu+InGame+..., the tour Spectator);
--   intro:   the turn intro ("Ready?" and its countdown), from a new turn start (turnsStarted changes) until the turn
--            clock first counts down. The clock's value during the intro is not a signal: before sudden death the
--            game reports TurnTimeRemaining 0 then, but in sudden death it keeps reporting the previous turn's
--            leftover (39340 for a whole intro, measured in game), so the hourglass sat on the "Ready?" text of every
--            sudden-death turn. A decrease of the value after the turn start is what ends the intro.
function HG.gate(m)
    if G.now - HG.groupsAt >= 0.1 then
        HG.groupsAt = G.now
        local over = false
        if wum.input and wum.input.groups then
            local ok, g = pcall(wum.input.groups)
            if ok and type(g) == "table" and #g > 0 then
                local menu, play = false, false
                for _, n in ipairs(g) do
                    if n == "Menu" then menu = true else play = true end
                end
                over = menu and not play
            end
        end
        HG.overlay = over
    end
    local ts = tonumber(m.turnsStarted)
    if ts and ts ~= HG.ts then
        -- A new turn (and the first one this client sees: its "Ready?" is up too until the turn clock first counts down).
        HG.tsAt, HG.turnRan = G.now, false
        HG.ts = ts
    end
    local tl = tonumber(m.turnMsLeft) or 0
    if not HG.turnRan and HG.tl and tl > 0 and tl < HG.tl then HG.turnRan = true end
    HG.tl = tl
    HG.intro = not HG.turnRan and G.now - HG.tsAt < 15
end

-- Called when a curse message arrives. `team` is the cursed team; `again` = that team's glass was already broken (a
-- hungry curse of more worms: a crack and a jolt, no second shatter). A late copy leaves the glass to the clock flags.
function HG.strike(live, team, again)
    AU.stop("pour")
    if not live then return end
    HG.beatTeam, HG.beatRgb = team, team and COLS.team[team] or nil
    if again then
        HG.jolt = max(HG.jolt, 0.8)
        AU.play("glass_crack", 0.9, 0.9)
        return
    end
    HG.state, HG.shAt, HG.jolt, HG.flash = "shatter", G.now, 1, 0.4
    HG.broke, HG.crack2, HG.shards = false, false, {}
    AU.play("glass_crack", 1.15, 0.85)
    U.log("sandtide: the hourglass strike beat, team " .. tostring(team))
end

-- The owner check of the pour loop (AU.sweep): the glass still running down in a match.
-- The clock counts as flowing for 1.5 s after it last moved (the round clock may step only once a second), so the
-- loop is not stopped and restarted between steps.
function HG.pourWanted()
    return HG.state == "run" and HG.team == TM.active and G.now - (HG.runAt or -10) < 1.5 and (HG.remain or 0) > 0 and (HG.remain or 0) <= 10500
        and not HG.overlay
end

-- The strike beat (seconds from the curse): the empty glass leaps to the centre of the screen, enlarged, over the
-- opening of the tour (0 to 0.4 s), cracks again (0.28 s), bursts (0.5 s: the shatter frames, glass shards and sand
-- flying across the screen), shows the water drop forming, then shrinks back to its place (1.35 to 1.85 s). It is
-- drawn whatever hides the hourglass otherwise (the letterbox, the turn intro), so it is always seen.
HG.BEAT = { grow = 0.4, crack = 0.28, brk = 0.5, fdt = 0.06, back = 1.35, done = 1.85 }
function HG.pop()
    if HG.state ~= "shatter" or not HG.shAt then return 0 end
    local u, B = G.now - HG.shAt, HG.BEAT
    if u < B.grow then return U.outBack(u / B.grow) end
    if u < B.back then return 1 end
    return 1 - U.smoother((u - B.back) / (B.done - B.back))
end
-- Seconds left of the beat (the tour's title banner waits for it).
function HG.beatLeft()
    if HG.state ~= "shatter" or not HG.shAt then return 0 end
    return max(0, HG.shAt + HG.BEAT.back - G.now)
end

-- Where the hourglass sits: bottom centre; during a turn intro aside, smaller, left of "Ready?" and its countdown
-- (measured in game: the intro text spans x 0.44 to 0.56 of the width, y 0.76 to 0.94); in the strike beat, centre
-- screen at 2.1 times. Returns the art's top-left corner, the scale and the beat's pop factor.
function HG.geom(nopop)
    local base = G.sh / 1080 * CFG.scale * 0.88
    local cx, cy, s = G.sw / 2, G.sh * 0.815 - 114 * base, base
    local k = HG.introK or 0
    if k > 0.001 then
        local si = base * 0.62
        local ix, iy = G.sw / 2 - G.sh * 0.37, G.sh * 0.935 - 114 * si
        cx, cy, s = U.lerp(cx, ix, k), U.lerp(cy, iy, k), U.lerp(s, si, k)
    end
    local P = nopop and 0 or HG.pop()
    if P > 0 then
        cx, cy, s = U.lerp(cx, G.sw / 2, P), U.lerp(cy, G.sh * 0.47, P), U.lerp(s, G.sh / 1080 * 2.1, P)
    end
    return cx - 64 * s, cy - 114 * s, s, P
end

-- Shards (HUD pixels): glass splinters spinning out under gravity and a spray of sand, from the glass's centre.
function HG.spawnShards()
    local x0, y0, s = HG.geom()
    local cx, cy = x0 + 64 * s, y0 + 100 * s
    local px = G.sh / 1080
    local list = {}
    local nG, nS = floor(44 * max(0.5, CFG.fxk.parts)), floor(70 * max(0.5, CFG.fxk.parts))
    for i = 1, nG + nS do
        local glass = i <= nG
        local a = math.random() * 6.283
        local sp = (glass and U.rand(380, 1050) or U.rand(120, 520)) * px
        local r = U.rand(0, 20) * s
        list[i] = { x = cx + cos(a) * r, y = cy + sin(a) * r * 1.4, vx = cos(a) * sp, vy = sin(a) * sp - U.rand(150, 420) * px,
                    rot = math.random() * 6.283, vr = U.rand(-14, 14),
                    len = (glass and U.rand(3.5, 11) or U.rand(0.8, 1.8)) * s,
                    life = glass and U.rand(0.8, 1.3) or U.rand(0.6, 1.1), age = 0, glass = glass,
                    rgb = glass and (HG.beatRgb and math.random() < 0.35 and HG.beatRgb or (math.random() < 0.5 and 0xE8F4FF or 0xBFDDF2)) or (math.random() < 0.6 and 0xF0D09A or 0xD8AE6E) }
    end
    HG.shards = list
end

function HG.updateShards()
    local dt = G.dt
    if dt <= 0 or #HG.shards == 0 then return end
    local g = 1500 * G.sh / 1080
    local live = 0
    for _, p in ipairs(HG.shards) do
        if p.age < p.life then
            p.age = p.age + dt
            p.vx, p.vy = p.vx * (1 - min(1, dt * 0.8)), p.vy + g * dt
            p.x, p.y, p.rot = p.x + p.vx * dt, p.y + p.vy * dt, p.rot + p.vr * dt
            live = live + 1
        end
    end
    if live == 0 then HG.shards = {} end
end

function HG.drawShards()
    for _, p in ipairs(HG.shards) do
        if p.age < p.life then
            local a = U.sat((p.life - p.age) / (p.life * 0.5))
            if p.glass then
                local c, sn = cos(p.rot) * p.len, sin(p.rot) * p.len
                local w = max(1.5, p.len * 0.22)
                pcall(wum.draw.hudLine, p.x - c, p.y - sn, p.x + c, p.y + sn, U.col(p.rgb, 0.9 * a), w)
                -- the glint: a bright core on the splinter, flickering as it spins
                pcall(wum.draw.hudLine, p.x - c * 0.4, p.y - sn * 0.4, p.x + c * 0.4, p.y + sn * 0.4,
                    U.col(0xFFFFFF, a * (0.5 + 0.5 * abs(sin(p.rot * 2)))), max(1, w * 0.45))
            else
                local r = p.len
                pcall(wum.draw.hudRect, p.x - r, p.y - r, p.x + r, p.y + r, U.col(p.rgb, 0.95 * a), true)
            end
        end
    end
end

-- The sand left in the top bulb for `remain` ms of `strike`. The levels are by volume, and the bulb narrows to the
-- neck, so a clock linear in time looks almost empty for the whole last half minute. The last 15 s keep a quarter of
-- the sand instead, so it visibly pours away while the cracks and the ticking build up; the rest drains evenly.
function HG.sandFrac(remain, strike)
    local last, keep = 15000, 0.25
    strike = max(strike, last + 1000)
    if remain <= last then return U.sat(keep * remain / last) end
    return U.sat(keep + (1 - keep) * (remain - last) / (strike - last))
end

function HG.img(name, rect, x0, y0, s, a, rgb)
    if a <= 0.003 then return end
    local t = TX.get(name)
    if not t then return end
    local k = s * 0.5
    pcall(wum.draw.hudImage, x0 + rect[1] * k, y0 + rect[2] * k, x0 + rect[3] * k, y0 + rect[4] * k, t,
        U.col(rgb or 0xFFFFFF, a))
end

-- Text centred on (cx, cy). With the display face: one draw, the outline baked in, a soft drop shadow (the engine's own
-- HUD text is outlined and shadowed the same way). `glow` only applies to the built-in face.
function HG.text(cx, cy, str, size, rgb, a, glow)
    if a <= 0.003 then return end
    local f = TX.font()
    if f then
        HG.topt = HG.topt or { font = f, align = "center", shadowOffset = { 0, 0 } }
        local o = HG.topt
        o.font, o.shadow = f, U.col(0x000000, 0.5 * a)
        o.shadowOffset[1], o.shadowOffset[2] = size * 0.045, size * 0.07
        -- the line's top is the capitals' top (outline included): 48 of the 56 atlas px a size unit stands for
        pcall(wum.draw.hudText, cx, cy - size * 0.43, str, U.col(rgb, a), size, o)
        return
    end
    local w = #str * size * 0.52
    local x, y = cx - w / 2, cy - size * 0.55
    local o = max(1, size * 0.06)
    local sc = U.col(COLS.shadow, a * 0.8)
    pcall(wum.draw.hudText, x + o * 1.6, y + o * 1.6, str, sc, size)
    pcall(wum.draw.hudText, x - o, y, str, sc, size)
    pcall(wum.draw.hudText, x + o, y, str, sc, size)
    pcall(wum.draw.hudText, x, y - o, str, sc, size)
    pcall(wum.draw.hudText, x, y + o, str, sc, size)
    if glow then pcall(wum.draw.hudText, x, y - o * 0.5, str, U.col(glow, a * 0.4), size) end
    pcall(wum.draw.hudText, x, y, str, U.col(rgb, a), size)
end

-- The state machine, every frame (also without drawing, so the sounds keep time). The glass shows the SHOWN team: the
-- one whose turn is live, or the one whose turn just ended until the next turn starts. Its sand is that team's own clock.
function HG.stageOf(remain, dead)
    if dead then return 3 end
    return remain <= 3000 and 3 or remain <= 8000 and 2 or remain <= 15000 and 1 or 0
end

function HG.update()
    local m = G.m
    if not (m and L.have) then
        if HG.state ~= "hidden" then HG.reset() end
        return
    end
    local roundMs = tonumber(m.roundMs) or L.roundMs or 300000
    if roundMs <= 0 then roundMs = L.roundMs or 300000 end
    local left = tonumber(m.roundMsLeft) or roundMs
    HG.elapsed, HG.roundMs = roundMs - left, roundMs
    TM.update(m)
    local k = TM.shown or 0
    HG.team, HG.full = k, TM.full or L.strikeMs or 180000
    HG.remain = TM.ms(k) or HG.full
    HG.running = k == TM.active and G.now - TM.runAt < 0.4
    HG.runAt = TM.runAt
    -- The hourglass steps aside while the tour's letterbox is up (the shatter itself always shows).
    HG.gate(m)
    local want = ((DIR.letter > 0.3 or BRK.showing()) and HG.state ~= "shatter") and 0 or 1
    if HG.overlay then want = 0 elseif HG.intro and HG.state ~= "shatter" then want = 0.6 end
    -- In a turn intro the hourglass slides aside (HG.geom) instead of fading out.
    local ik = (HG.intro and not HG.overlay and HG.state ~= "shatter") and 1 or 0
    if HG.introK < ik then HG.introK = min(ik, HG.introK + G.dt * 3.5) else HG.introK = max(ik, HG.introK - G.dt * 2.5) end
    if HG.alpha < want then HG.alpha = min(want, HG.alpha + G.dt * 2) else HG.alpha = max(want, HG.alpha - G.dt * (HG.overlay and 12 or 3)) end

    if HG.state == "hidden" then HG.state, HG.prevK = "run", k end
    local dead = TM.spent(k) or TM.empty(k) or HG.remain <= 0
    local switched = k ~= HG.prevK
    if switched then
        -- The next team's glass: the sand eases over 0.35 s, and the cracks of a glass already low appear silently.
        HG.prevK, HG.lastSec = k, nil
        HG.xf = { from = HG.frac or 1, at = G.now }
        HG.crack = HG.stageOf(HG.remain, dead)
    end
    if HG.state ~= "shatter" then
        local to = TM.spent(k) and "spent" or (dead and "empty" or "run")
        if to == "empty" and HG.state == "run" and not switched then
            AU.play("glass_crack", 1.0, 0.8)
            HG.jolt = 1
        end
        HG.state = to
    end
    local frac = HG.sandFrac(HG.remain, HG.full)
    if HG.xf then
        local t = (G.now - HG.xf.at) / 0.35
        if t >= 1 then HG.xf = nil else frac = U.lerp(HG.xf.from, frac, U.smooth(t)) end
    end
    HG.frac = frac

    if HG.state == "run" or HG.state == "empty" then
        -- Cracks at 0:15, 0:08, 0:03; a tick every second of the last 15 (only while the clock runs).
        local stage = HG.stageOf(HG.remain, HG.state == "empty")
        if stage > HG.crack then
            if HG.crack > 0 or stage == 1 or HG.running then
                AU.play("glass_crack", 0.85, 0.95 + 0.1 * stage)
                HG.jolt = 0.6 + 0.2 * stage
            end
            HG.crack = stage
        elseif stage < HG.crack then
            HG.crack = stage   -- a test that rewinds the clock
        end
        local sec = ceil(HG.remain / 1000)
        if HG.state == "run" and HG.remain <= 15000 and HG.remain > 0 and HG.running and HG.lastSec and sec < HG.lastSec then
            -- Soft: from 0.16 at 0:15 to about 0.27 at 0:01 (times the setting).
            AU.play(sec % 2 == 0 and "tick" or "tock", 1 + 0.05 * (15 - sec), 1 + (15 - sec) * 0.012)
            HG.beat = G.now
        end
        HG.lastSec = sec
        -- The only hourglass ambience: a faint pour over the last 10 s while the clock runs (stopped the moment the
        -- glass is empty, the clock stops, the strike comes or a menu opens).
        if HG.pourWanted() then
            AU.loop("pour", "sand_pour_loop", 1, 1, 11, HG.pourWanted)
        else
            AU.stop("pour")
        end
    elseif HG.state == "shatter" then
        local u, B = G.now - HG.shAt, HG.BEAT
        if u >= B.crack and not HG.crack2 then
            HG.crack2, HG.jolt = true, 1
            AU.play("glass_crack", 1.15, 1.12)
        end
        if u >= B.brk and not HG.broke then
            HG.broke, HG.flash, HG.jolt = true, 1, 1.3
            AU.play("glass_shatter", 1)
            HG.spawnShards()
        end
        if u > B.done then HG.state, HG.crack = "spent", 3 end
    else
        AU.stop("pour")
        HG.crack = 3
    end
    HG.updateShards()
    WG.update(m)
    HG.jolt = HG.jolt * exp(-G.dt * 7)
    HG.flash = HG.flash * exp(-G.dt * 5)
end

HG.PLATE = 27      -- the plate's text size (HUD px at 1080p and size 1)
function HG.draw()
    if HG.state == "hidden" or not G.m then return end
    -- The pills, the water gauge and the hints hang off the glass's own place, so the beat's pop does not move them.
    local bx, by, bs = HG.geom(true)
    PL.draw(bx, by, bs, HG.alpha)
    WG.draw(bx, by, bs, HG.alpha)
    HN.draw(bx, by, bs, HG.alpha)
    local x0, y0, s, P = HG.geom()
    local a = HG.alpha
    if P > 0 then a = U.lerp(a, 1, U.sat(P)) end
    if a <= 0.01 then
        HG.drawShards()
        return
    end
    -- Shake: a jolt at each crack and the strike; a tremble while the empty glass waits.
    local jx, jy = 0, 0
    local amp = HG.jolt * 5 * s + (HG.state == "empty" and 1.3 * s or 0)
    if amp > 0.05 then
        jx = (sin(G.now * 71) + 0.6 * sin(G.now * 113 + 1)) * amp
        jy = (sin(G.now * 89 + 2) + 0.5 * sin(G.now * 131)) * amp * 0.6
    end
    x0, y0 = x0 + jx, y0 + jy
    local st = HG.state
    local tc = COLS.team[HG.team] or COLS.bone
    HG.img("hud/hg_shadow", R.full, x0, y0, s, a * 0.9)
    local bu = st == "shatter" and (G.now - HG.shAt) or 0     -- seconds into the strike beat

    if st == "run" or st == "empty" or (st == "shatter" and not HG.broke) then
        if st == "shatter" then st = "empty" end   -- the whole, empty glass until it bursts
        local frac = st == "empty" and 0 or HG.frac
        local lowT = HG.remain <= 15000 and (1 - HG.remain / 15000) or 0
        if st == "empty" then lowT = 1 end
        -- The pulse follows the tick: a beat at each second, decaying.
        local beat = HG.beat and exp(-(G.now - HG.beat) * 4) or 0
        if st == "empty" then beat = 0.5 + 0.5 * sin(G.now * 9) end
        local glowA = lowT > 0 and (0.25 + 0.35 * lowT + 0.4 * beat) or 0
        HG.img("hud/hg_shadow_glass", R.full, x0, y0, s, a)
        HG.img("hud/hg_glow", R.full, x0, y0, s, a * glowA, st == "empty" and 0xFF7050 or 0xFFFFFF)
        HG.img("hud/hg_glass_back", R.full, x0, y0, s, a)
        -- Sand: 16 levels each, crossfaded between the two nearest. The bottom is the complement (volume kept).
        local lv = frac * 15
        local i0 = floor(lv)
        local f = lv - i0
        if i0 >= 15 then i0, f = 15, 0 end
        HG.img(HGN.top[i0], R.top, x0, y0, s, a)
        if f > 0.01 and i0 < 15 then HG.img(HGN.top[i0 + 1], R.top, x0, y0, s, a * f) end
        if frac > 0.002 then
            local fr = floor(G.now * 12) % 6
            HG.img(HGN.stream[fr], R.stream, x0, y0, s, a * (HG.running and 1 or 0.75))
        end
        local b0 = 15 - i0
        HG.img(HGN.bot[b0], R.bot, x0, y0, s, a)
        if f > 0.01 and b0 > 0 then HG.img(HGN.bot[b0 - 1], R.bot, x0, y0, s, a * f) end
        HG.img("hud/hg_glow_inner", R.full, x0, y0, s, a * glowA)
        HG.img("hud/hg_glass_front", R.full, x0, y0, s, a)
        local ck = HG.state == "shatter" and 3 or HG.crack
        if ck > 0 then HG.img(HGN.crack[ck], R.full, x0, y0, s, a) end
        HG.img("hud/hg_frame", R.full, x0, y0, s, a)
        HG.img("hud/hg_plate", R.plate, x0, y0, s, a)
        HG.img("hud/hg_plate_glow", R.plate, x0, y0, s, a * 0.22, tc)   -- the plate carries the team's colour
        local txt, rgb, glow
        if st == "empty" then
            txt, rgb, glow = "0:00", (sin(G.now * 9) > -0.2) and COLS.red or COLS.ember, COLS.red
            HG.img("hud/hg_plate_glow", R.plate, x0, y0, s, a * (0.45 + 0.35 * beat), COLS.red)
        else
            txt = U.mmss(HG.remain)
            if lowT > 0 then
                rgb, glow = COLS.amber, COLS.ember
                HG.img("hud/hg_plate_glow", R.plate, x0, y0, s, a * (0.2 + 0.5 * beat), COLS.ember)
            else
                rgb = COLS.bone
            end
        end
        HG.text(x0 + 64 * s, y0 + 210 * s, txt, HG.PLATE * s, rgb, a, glow)
    else
        -- A spent glass: the broken frame on its spilled sand, the plate saying SPENT.
        HG.img("hud/hg_frame", R.full, x0, y0, s, a)
        if st == "shatter" then
            local fr = floor((bu - HG.BEAT.brk) / HG.BEAT.fdt)
            if fr <= 11 then
                HG.img(HGN.shatter[fr], R.shatter, x0, y0, s, a)
            else
                HG.img("hud/hg_sand_spill", R.spill, x0, y0, s, a)
            end
        else
            HG.img("hud/hg_sand_spill", R.spill, x0, y0, s, a)
        end
        HG.img("hud/hg_plate", R.plate, x0, y0, s, a)
        local pulse = 0.5 + 0.5 * sin(G.now * 1.6)
        HG.img("hud/hg_plate_glow", R.plate, x0, y0, s, a * (0.2 + 0.1 * pulse), tc)
        if st == "shatter" then
            HG.text(x0 + 64 * s, y0 + 210 * s, "0:00", HG.PLATE * s, COLS.red, a, COLS.red)
        else
            HG.text(x0 + 64 * s, y0 + 210 * s, "SPENT", (HG.PLATE - 4) * s, COLS.sand, a, COLS.ember)
        end
        if HN.setting("hungry", true) then
            HG.img("hud/pill_glyph_hungry", { 0, 0, 32, 32 }, x0 + 104 * s, y0 + 200 * s, s * 0.75, a * 0.8, COLS.ember)
        end
    end
    if HG.flash > 0.02 then
        HG.img("hud/hg_glow", R.full, x0, y0, s, HG.flash, 0xFFE0B0)
        -- The beat is in the cursed team's colour.
        if HG.beatRgb then HG.img("hud/hg_glow", R.full, x0, y0, s, U.sat(HG.flash * 0.9), HG.beatRgb) end
    end
    if st == "empty" and HG.state == "shatter" and HG.beatRgb then
        HG.img("hud/hg_glow", R.full, x0, y0, s, a * 0.55 * U.sat(P), HG.beatRgb)
    end
    HG.drawShards()
end

-- Team clocks (Sandtide.Clock, Sandtide.State): what the sim says each team has left, plus the live decrease of the
-- game's turn clock since the last message (the sim's own d <= 140 rule), so the sand runs smoothly in between.
function TM.reset()
    TM.c, TM.flags, TM.active, TM.full, TM.have = {}, 0, -1, 180000, false
    TM.cursed, TM.freed, TM.seen, TM.beaten, TM.struck = {}, {}, {}, {}, {}
    TM.acc, TM.lastLeft, TM.runAt, TM.shown, TM.brk = 0, nil, -10, nil, nil
end

local function flagBit(k, which) return ((TM.flags >> (2 * k + which)) & 1) == 1 end
function TM.empty(k) return flagBit(k, 0) end
function TM.spent(k) return TM.beaten[k] == true or flagBit(k, 1) end
-- Team k has had worms cursed (a strike that spared everyone is only an empty glass): the pill's skull.
function TM.cursedTeam(k) return TM.struck[k] == true or flagBit(k, 1) end
-- Milliseconds left on team k's glass as displayed (nil: no such team).
function TM.ms(k)
    local c = TM.c[k]
    if not c then return nil end
    if k == TM.active then return max(0, c - TM.acc) end
    return c
end

function TM.update(m)
    local left = tonumber(m.turnMsLeft)
    if left and TM.lastLeft and TM.active >= 0 and not TM.brk then
        local d = TM.lastLeft - left
        if d > 0 and d <= 140 then TM.acc, TM.runAt = TM.acc + d, G.now end
    end
    TM.lastLeft = left
end

function MSG.clock(p)
    local f = U.split(tostring(p and p.value or ""), "|")
    if f[1] ~= "v1" then return end
    local act = math.tointeger(tonumber(f[2])) or -1
    if act >= 0 and TM.active < 0 then
        U.log(string.format("sandtide: hud turn start team=%d clock=%s", act, tostring(f[3])))
    end
    if act < 0 and TM.active >= 0 then
        -- The turn is over: the displayed value (the clock at the last message minus the live decrease) against the
        -- sim's final value for the team, which the display snaps to.
        local k = TM.active
        local cs = U.split(f[3] or "", ",")
        local final = tonumber(cs[k + 1])
        local shown = TM.ms(k)
        if final and shown then
            U.log(string.format("sandtide: hud turn end team=%d displayed=%.0f clock=%.0f diff=%.0f", k, shown, final,
                shown - final))
        end
    end
    local cs = U.split(f[3] or "", ",")
    for k = 0, 3 do
        local v = tonumber(cs[k + 1])
        TM.c[k] = (v and v >= 0) and v or nil
    end
    TM.flags = math.tointeger(tonumber(f[4])) or 0
    TM.full = tonumber(f[6]) or TM.full
    TM.have, TM.active, TM.acc = true, act, 0
    if act >= 0 then TM.shown = act end
end

-- Sandtide.State "freed=slot:walk:jump,...|cursed=slot,...|brk=<line or ->": the whole curse state, sent at every turn
-- start (a client that joined late or reloaded learns who is cursed and who is free).
function MSG.state(p)
    local freed, cursed, missing = {}, {}, {}
    for _, part in ipairs(U.split(tostring(p and p.value or ""), "|")) do
        local key, val = string.match(part, "^(%w+)=(.*)$")
        if key == "freed" then
            for _, e in ipairs(U.split(val, ",")) do
                local slot = math.tointeger(tonumber(U.split(e, ":")[1]))
                if slot then freed[slot] = true end
            end
        elseif key == "cursed" then
            for _, e in ipairs(U.split(val, ",")) do
                local slot = math.tointeger(tonumber(e))
                if slot and slot >= 0 and slot < GSLOTS() then cursed[slot] = true end
            end
        elseif key == "brk" then
            TM.brk = (val ~= "-" and val ~= "") and val or nil
        end
    end
    TM.freed, TM.cursed = freed, cursed
    for slot in pairs(cursed) do
        if not CU.w[slot] and not freed[slot] then missing[#missing + 1] = slot end
    end
    if #missing > 0 then
        table.sort(missing)
        CU.begin({ slots = missing, holdTicks = 0, tick = 0, intro = 60, per = 175, outro = 50, status = "state", at = G.now,
                   team = nil }, false)
    end
end

-- Sandtide.Break (the break-out, st-10): "a,id,slot,tick,closeTick" opens the armed window (it closes at closeTick); any
-- other kind ("c" cancelled, "s" started, "x" aborted, "e" ended) closes it. The cinematic is not this file's yet.
function MSG.brk(p)
    local f = U.split(tostring(p and p.value or ""), ",")
    if f[1] == "a" then
        local t0 = tonumber(f[4]) or G.tick
        local t1 = tonumber(f[5])
        HN.arm = { id = tonumber(f[2]), slot = math.tointeger(tonumber(f[3])), tick = t0,
                   win = (t1 and t1 > t0) and (t1 - t0) or 200 }   -- the window length in sim ticks
        HN.waitId = nil
    elseif f[1] == "w" then
        -- "w,id,slot,tick": a second JUMP came before the sim's minimum gap: say wait until the gap is over.
        local arm = HN.arm
        if arm and arm.id == tonumber(f[2]) then HN.waitId = arm.id end
    elseif f[1] == "f" then
        -- "f,0,slot,tick": the worm has used a weapon this turn; the sim refuses a break-out until the next turn.
        local ok, t = pcall(wum.game.turn)
        HN.lock = { slot = math.tointeger(tonumber(f[3])), idx = ok and type(t) == "table" and t.index or nil }
        HN.arm, HN.waitId = nil, nil
    else
        HN.arm, HN.waitId = nil, nil
    end
end

-- The team pills: one per team in the match, in the team's colour, the shown team's larger and glowing. Empty: a
-- cracked glass and a red 0:00. Cursed: a sand skull.
local PLR, GLR = { 0, 0, 128, 44 }, { 0, 0, 32, 32 }
PL.K = 1.6
-- The height of the row of pills over the glass (the shown team's pill is the tallest), in the glass's scale units.
function PL.rowH() return 22 * PL.K * 1.25 end
function U.mix(a, b, t)
    local function ch(sh) return floor(((a >> sh) & 255) * (1 - t) + ((b >> sh) & 255) * t + 0.5) end
    return (ch(16) << 16) | (ch(8) << 8) | ch(0)
end

function PL.draw(x0, y0, s0, a)
    if a <= 0.01 then return end
    local s = s0 * PL.K    -- well over the art's nominal size: the pills are the chess clock, read at a glance at 720p
    local ks = {}
    for k = 0, 3 do if TM.c[k] then ks[#ks + 1] = k end end
    if #ks == 0 then return end
    local gap, total = 6 * s, 0
    for _, k in ipairs(ks) do total = total + 64 * s * (k == HG.team and 1.25 or 1) end
    total = total + gap * (#ks - 1)
    local x = x0 + 64 * s0 - total / 2
    for _, k in ipairs(ks) do
        local act = k == HG.team
        local ps = act and 1.25 or 1
        local w, h = 64 * s * ps, 22 * s * ps
        local y = y0 - 4 * s0 - h
        local ms = TM.ms(k) or 0
        local spent = TM.cursedTeam(k)
        local empty = TM.spent(k) or TM.empty(k) or ms <= 0
        local tc = COLS.team[k] or COLS.bone
        local body = spent and U.mix(tc, 0x6A5A40, 0.65) or (empty and U.mix(tc, 0x2A0A06, 0.55) or tc)
        local pa = a * (act and 1 or 0.85)
        if act then
            local pulse = 0.5 + 0.5 * sin(G.now * (HG.running and 6 or 2.5))
            HG.img("hud/pill_glow", PLR, x - 2 * s, y - 2 * s, s * ps * 1.06, pa * (0.35 + 0.3 * pulse), tc)
        end
        HG.img("hud/pill_bg", PLR, x, y, s * ps, pa, body)
        HG.img("hud/pill_frame", PLR, x, y, s * ps, pa, act and 0xFFFFFF or 0xB8A888)
        local glyph, grgb, trgb = "hud/pill_glyph_glass", 0xFFFFFF, COLS.white
        if spent then glyph, grgb, trgb = "hud/pill_glyph_skull", COLS.sand, COLS.sand
        elseif empty then glyph, grgb, trgb = "hud/pill_glyph_crack", COLS.red, COLS.red end
        HG.img(glyph, GLR, x + 6 * s * ps, y + 3 * s * ps, s * ps, pa, grgb)
        HG.text(x + 42.5 * s * ps, y + 11.2 * s * ps, U.mmss(ms), 15.5 * s * ps, trgb, pa)
        x = x + w + gap
    end
end

-- The water gauge: a small drop beside the glass filling as the round clock (the scheme's RoundTime, 5:00) runs
-- down; "RISING" once the water has begun to rise.
function WG.update(m)
    local flood = m.suddenDeath == true or (HG.elapsed or 0) >= (HG.roundMs or 1e9)
    if flood and not WG.flood then
        WG.flood = true
        if G.now - (HG.shAt or -100) > 2 then
            AU.play("rumble", 0.85, 0.7)
            BAN.show("THE TIDE RISES", "the drowned sands awaken", COLS.water, 4)
        end
    end
end

function WG.draw(x0, y0, s, a)
    if a <= 0.01 then return end
    local roundMs = HG.roundMs or 300000
    local elapsed = HG.elapsed or 0
    local flood = WG.flood == true
    local wl = max(0, roundMs - elapsed)
    local fill = flood and 1 or U.sat(elapsed / roundMs)
    local sg = s * 0.62
    local px, py = x0 + 134 * s, y0 + 84 * s          -- the drop's top-left
    local ox, oy = px - 80 * sg / 2, py - 128 * sg / 2
    local lv = fill * 8
    local i0 = min(8, floor(lv))
    local f = lv - i0
    local bob = flood and sin(G.now * 2.2) * 1.2 * s or 0
    local da = a * (flood and (0.85 + 0.15 * sin(G.now * 3)) or 1)
    HG.img(HGN.drop[i0], R.drop, ox, oy + bob, sg, da)
    if f > 0.01 and i0 < 8 then HG.img(HGN.drop[i0 + 1], R.drop, ox, oy + bob, sg, da * f) end
    HG.text(px + 24 * sg, py + 64 * sg + 13 * s, flood and "RISING" or U.mmss(wl), (flood and 17 or 20) * s, COLS.water, a,
        COLS.deep)
end

-- Break-out hints. A cursed, not freed worm on its own turn (played on this machine) gets "JUMP to tear free" above
-- the pills; during the armed window it becomes "Aim to choose | JUMP to tear | BACKFLIP to stop" with a ring of the
-- window's time and a fan of the four techniques beside the worm, the one under the aim lit.
HN.k = 0
HN.TECH = { "SHARD", "HEAVE", "REND", "GNAW" }    -- top to bottom: the aim pitch's bands from above +40 down to below -25
function HN.setting(key, default)
    if wum.rules and wum.rules.setting then
        local ok, v = pcall(wum.rules.setting, key)
        if ok and v ~= nil then return v end
    end
    return default
end

-- The slot of the active worm when the hint applies to it.
function HN.slot()
    local ok, t = pcall(wum.game.turn)
    if not (ok and type(t) == "table" and t.mine == true and t.phase == "play") then return nil end
    local slot = math.tointeger(tonumber(t.worm))
    if not slot or not TM.cursed[slot] or TM.freed[slot] then return nil end
    local w = G.byslot[slot]
    if not (w and w.alive) then return nil end
    return slot
end

function HN.band(aim)
    local deg = (tonumber(aim) or 0) * 180 / pi
    if deg > 40 then return 1 elseif deg > 10 then return 2 elseif deg > -25 then return 3 end
    return 4
end

-- What stops a JUMP from reaching the worm on this machine, as the hint's text, or nil. The first-person and blimp
-- views and the weapon panel switch the worm's input group (WormMoving) off, so no JUMP press is ever sent to the sim;
-- it cannot be read from the sim, so this only changes the local hint.
HN.MIN_TICKS = 25    -- the sim's BRK.MIN
function HN.viewBlock()
    if not (wum.input and wum.input.groups) then return nil end
    local ok, g = pcall(wum.input.groups)
    if not ok or type(g) ~= "table" or #g == 0 then return nil end
    local set, others = {}, false
    for _, n in ipairs(g) do
        set[n] = true
        if n ~= "Menu" then others = true end
    end
    if not others then return "Close the menu to JUMP" end
    if set.WormFirstPersonAiming then return "Leave first-person view to JUMP" end
    if set.WormMoving == nil and (set.CameraSelect or set.Flying or set.ManualCam) then return "Leave this view to JUMP" end
    return nil
end

function HN.draw(x0, y0, s, a)
    local slot = HN.setting("breakout", true) ~= false and HN.slot() or nil
    local arm = HN.arm
    if arm and (arm.slot ~= slot or G.tick > arm.tick + arm.win + 5) then arm = nil; HN.arm = nil end
    local lock = HN.lock
    if lock then
        local ok, t = pcall(wum.game.turn)
        if not (ok and type(t) == "table" and t.index == lock.idx and lock.slot == slot) then lock = nil; HN.lock = nil end
    end
    local want = slot and 1 or 0
    if HN.k < want then HN.k = min(want, HN.k + G.dt * 5) else HN.k = max(want, HN.k - G.dt * 5) end
    local k = HN.k * a
    if k <= 0.01 then return end
    local blocked = slot and HN.viewBlock() or nil
    if lock then arm = nil end
    local waiting = arm and HN.waitId == arm.id and G.tick < arm.tick + HN.MIN_TICKS + 2
    local txt = "JUMP to tear free"
    if lock then txt = "Already fired - no tear this turn"
    elseif blocked then txt = blocked
    elseif waiting then txt = "Wait ...  |  then JUMP to tear"
    elseif arm then txt = "Aim to choose  |  JUMP to tear  |  BACKFLIP to stop" end
    if blocked or lock then arm = nil end
    local ts = 25 * s
    local tw = TX.textW(txt, ts)
    local cx = x0 + 64 * s
    local bot = y0 - 4 * s - PL.rowH() * s - 9 * s
    local top = bot - 36 * s
    local pulse = 0.5 + 0.5 * sin(G.now * 4)
    pcall(wum.draw.hudRect, cx - tw / 2 - 16 * s, top, cx + tw / 2 + 16 * s, bot, U.col(0x120904, 0.72 * k), true)
    pcall(wum.draw.hudLine, cx - tw / 2 - 16 * s, bot, cx + tw / 2 + 16 * s, bot, U.col(COLS.amber, (0.5 + 0.3 * pulse) * k), 2 * s)
    local dim = lock or blocked
    HG.text(cx, (top + bot) / 2, txt, ts, arm and COLS.amber or COLS.bone, dim and k * 0.7 or k, arm and COLS.ember or nil)
    if not arm then return end
    -- The window's time: a ring at the banner's left end, emptying over the window (4 s).
    local frac = U.sat((arm.tick + arm.win - G.tick) / max(1, arm.win))
    local rx, ry, rr = cx - tw / 2 - 36 * s, (top + bot) / 2, 12 * s
    local n, segs = 24, 24
    for i = 0, n - 1 do
        local a0, a1 = -pi / 2 + i / n * 2 * pi, -pi / 2 + (i + 1) / n * 2 * pi
        local on = (i + 0.5) / segs <= frac
        pcall(wum.draw.hudLine, rx + cos(a0) * rr, ry + sin(a0) * rr, rx + cos(a1) * rr, ry + sin(a1) * rr,
            U.col(on and COLS.amber or COLS.shadow, (on and 0.95 or 0.5) * k), 3.2 * s)
    end
    -- The fan beside the worm.
    local w = G.byslot[slot]
    if w and wum.render and wum.render.worldToScreen then
        local wx, wy, wz = U.vx(w.pos)
        local ok, sx, sy = pcall(wum.render.worldToScreen, { x = wx, y = wy + 14, z = wz })
        if ok and type(sx) == "number" and type(sy) == "number" then
            local lit = HN.band(w.aim)
            for i, name in ipairs(HN.TECH) do
                local on = i == lit
                local yy = sy - 84 * s + (i - 1) * 38 * s
                local ox = sx + 52 * s + (on and 10 * s or 0)
                pcall(wum.draw.hudRect, ox - 6 * s, yy - 17 * s, ox + 112 * s, yy + 17 * s, U.col(on and 0x3A2208 or 0x120904, (on and 0.88 or 0.5) * k), true)
                if on then pcall(wum.draw.hudRect, ox - 6 * s, yy - 17 * s, ox - 1 * s, yy + 17 * s, U.col(COLS.amber, k), true) end
                HG.text(ox + 53 * s, yy, name, (on and 27 or 23) * s, on and COLS.amber or COLS.bone, (on and 1 or 0.7) * k, on and COLS.ember or nil)
            end
        end
    end
end

-------------------------------------------------------------------------------------------------------------- 4.
-- The sand line. The land under a grid is found with vertical landRay casts (spread over frames), then:
--   * the sheet: a translucent sand-haze plane at the line height over the land below it (one kept mesh);
--   * the ribbon: a glowing curtain where the line meets the land (marching squares on the grid; one kept mesh);
--   * grains and puffs drifting along the ribbon near the camera.
function LN.reset()
    if LN.sheet then pcall(wum.draw.freeMesh, LN.sheet) end
    if LN.ribbon then pcall(wum.draw.freeMesh, LN.ribbon) end
    LN.sheet, LN.ribbon, LN.probe, LN.nextProbe, LN.segs, LN.ns, LN.flare, LN.off = nil, nil, nil, 0, {}, 0, 0, false
    LN.job, LN.jobArg = nil, nil
    LN.k = 0.5
end

function LN.startProbe()
    local m = G.m
    if not (m and L.have and wum.game.landRay) then return end
    local x0, _, z0 = U.vx(m.landMin)
    local x1, _, z1 = U.vx(m.landMax)
    if not (x0 and x1 and z0 and z1) then return end
    -- The box can reach the arena edge (+-1500); 72 x 72 rays cover it at about 40 units.
    local n = 72
    local dx, dz = (x1 - x0) / (n - 1), (z1 - z0) / (n - 1)
    if dx <= 0 or dz <= 0 then return end
    local top = max(L.maxY or L.line, L.line) + 40
    local bot = min(L.minY or L.line, L.line) - 40
    LN.probe = { n = n, x0 = x0, z0 = z0, dx = dx, dz = dz, i = 0, h = {}, top = top, bot = bot, t0 = G.now }
end

function LN.stepProbe()
    local p = LN.probe
    local total = p.n * p.n
    local budget = 48
    while budget > 0 and p.i < total do
        local i = p.i
        local gx, gz = i % p.n, i // p.n
        local x, z = p.x0 + gx * p.dx, p.z0 + gz * p.dz
        local ok, t, why = pcall(wum.game.landRay, x, p.top, z, x, p.bot, z)
        -- nil alone = no land here; nil, "budget" = the frame's rays are spent, go on next frame; nil, "unavailable"
        -- can clear later (a landscape the sweep cannot take yet), so try the whole probe again in 10 s.
        if not ok then LN.probe = nil; LN.off = true; U.warn("sandtide: landRay: " .. tostring(t)); return end
        if t == nil and why == "budget" then return end
        if t == nil and why == "unavailable" then LN.probe = nil; LN.nextProbe = G.now + 10; return end
        if type(t) == "number" then p.h[i] = p.top + t * (p.bot - p.top) else p.h[i] = false end
        p.i = i + 1
        budget = budget - 1
    end
    if p.i >= total then
        LN.probe = nil
        LN.nextProbe = G.now + 30
        -- The build runs over several frames (each callback has an instruction budget).
        LN.job = coroutine.create(LN.build)
        LN.jobArg = p
    end
end

-- Marching squares on the probed heights, then the two meshes.
function LN.build(p)
    local n, h, line = p.n, p.h, L.line
    local water = G.m and tonumber(G.m.waterLevel) or -1e9
    local segs, ns = {}, 0
    local pts = {}
    local yield = coroutine.yield
    -- Marching squares: corners in order (x0,z0) (x1,z0) (x1,z1) (x0,z1); each edge whose ends straddle the line
    -- gives a crossing point.
    local cx, cz, ch = {}, {}, {}
    for gz = 0, n - 2 do
        if gz % 6 == 5 then yield() end
        for gx = 0, n - 2 do
            local i0 = gz * n + gx
            local h00, h10, h01, h11 = h[i0], h[i0 + 1], h[i0 + n], h[i0 + n + 1]
            if h00 and h10 and h01 and h11 then
                local x0, z0 = p.x0 + gx * p.dx, p.z0 + gz * p.dz
                local x1, z1 = x0 + p.dx, z0 + p.dz
                cx[1], cz[1], ch[1] = x0, z0, h00
                cx[2], cz[2], ch[2] = x1, z0, h10
                cx[3], cz[3], ch[3] = x1, z1, h11
                cx[4], cz[4], ch[4] = x0, z1, h01
                local np = 0
                for e = 1, 4 do
                    local f = e % 4 + 1
                    local ha, hb = ch[e], ch[f]
                    if (ha >= line) ~= (hb >= line) then
                        local t = (line - ha) / (hb - ha)
                        pts[np + 1], pts[np + 2] = cx[e] + (cx[f] - cx[e]) * t, cz[e] + (cz[f] - cz[e]) * t
                        np = np + 2
                    end
                end
                if np >= 4 and ns < 1400 then
                    segs[ns * 4 + 1], segs[ns * 4 + 2], segs[ns * 4 + 3], segs[ns * 4 + 4] = pts[1], pts[2], pts[3], pts[4]
                    ns = ns + 1
                    if np >= 8 then
                        segs[ns * 4 + 1], segs[ns * 4 + 2], segs[ns * 4 + 3], segs[ns * 4 + 4] = pts[5], pts[6], pts[7], pts[8]
                        ns = ns + 1
                    end
                end
            end
        end
    end
    LN.segs, LN.ns = segs, ns

    -- The ribbon: per segment two quads, the glow peaks at the line and fades above and below.
    if LN.ribbon then pcall(wum.draw.freeMesh, LN.ribbon); LN.ribbon = nil end
    if ns > 0 then
        local v, idx, nv = {}, {}, 0
        local rows = { { 16, 0 }, { 1, 1 }, { -7, 0 } }
        for s = 0, ns - 1 do
            if s % 300 == 299 then yield() end
            local ax, az, bx, bz = segs[s * 4 + 1], segs[s * 4 + 2], segs[s * 4 + 3], segs[s * 4 + 4]
            local ua, ub = (ax + az) / 48, (bx + bz) / 48
            local nx, nz = bz - az, -(bx - ax)
            local base = nv
            for r = 1, 3 do
                local dy, al = rows[r][1], rows[r][2]
                for e = 0, 1 do
                    local x, z, u = e == 0 and ax or bx, e == 0 and az or bz, e == 0 and ua or ub
                    local o = nv * 12
                    v[o + 1], v[o + 2], v[o + 3] = x, line + dy, z
                    v[o + 4], v[o + 5], v[o + 6] = nx, 0, nz
                    v[o + 7], v[o + 8] = u, (r - 1) * 0.5
                    v[o + 9], v[o + 10], v[o + 11], v[o + 12] = 1, 1, 1, al
                    nv = nv + 1
                end
            end
            for r = 0, 1 do
                local a, b = base + r * 2 + 1, base + r * 2 + 2
                local c, d = a + 2, b + 2
                local k = #idx
                idx[k + 1], idx[k + 2], idx[k + 3], idx[k + 4], idx[k + 5], idx[k + 6] = a, b, c, b, d, c
            end
        end
        local ok, hnd = pcall(wum.draw.newMesh, v, idx, "pntc")
        if ok and hnd then LN.ribbon = hnd else U.warn("sandtide: ribbon mesh: " .. tostring(hnd)) end
    end

    -- The sheet: alpha 1 where there is land at or under the line (and not deep under the sea), 0 elsewhere.
    if LN.sheet then pcall(wum.draw.freeMesh, LN.sheet); LN.sheet = nil end
    if line > water - 4 then
        local v, idx = {}, {}
        local al = {}
        for i = 0, n * n - 1 do
            local hh = h[i]
            -- A haze over the land just under the line (deepest 40 units below it fade out), never over water.
            al[i] = (hh and hh > water + 1) and U.sat((hh - (line - 40)) / 40) or 0
        end
        for i = 0, n * n - 1 do
            if i % 1500 == 1499 then yield() end
            local gx, gz = i % n, i // n
            local x, z = p.x0 + gx * p.dx, p.z0 + gz * p.dz
            local o = i * 12
            v[o + 1], v[o + 2], v[o + 3] = x, line, z
            v[o + 4], v[o + 5], v[o + 6] = 0, 1, 0
            v[o + 7], v[o + 8] = x / 90, z / 90
            v[o + 9], v[o + 10], v[o + 11], v[o + 12] = 1, 1, 1, al[i]
        end
        for gz = 0, n - 2 do
            for gx = 0, n - 2 do
                local a = gz * n + gx
                if al[a] > 0 or al[a + 1] > 0 or al[a + n] > 0 or al[a + n + 1] > 0 then
                    local k = #idx
                    idx[k + 1], idx[k + 2], idx[k + 3] = a + 1, a + n + 1, a + 2
                    idx[k + 4], idx[k + 5], idx[k + 6] = a + 2, a + n + 1, a + n + 2
                end
            end
        end
        if #idx > 0 then
            local ok, hnd = pcall(wum.draw.newMesh, v, idx, "pntc")
            if ok and hnd then LN.sheet = hnd else U.warn("sandtide: sheet mesh: " .. tostring(hnd)) end
        end
    end
    U.log(string.format("sandtide: sand line mapped in %.1f s: %d contour segments, sheet %s", G.now - p.t0, ns,
        LN.sheet and "on" or "off"))
end

function LN.update()
    if not (L.have and G.m) then return end
    if LN.off then return end
    if LN.job then
        local ok, err = coroutine.resume(LN.job, LN.jobArg)
        if not ok then U.warn("sandtide: line build: " .. tostring(err)); LN.job = nil; LN.off = true
        elseif coroutine.status(LN.job) == "dead" then LN.job = nil end
    elseif LN.probe then
        if not DIR.active and not BRK.showing() then LN.stepProbe() end   -- the shows need the frame's rays
    elseif G.now >= LN.nextProbe and not DIR.active and not BRK.showing() then LN.startProbe() end
    -- Intensity: calm at first, rising as the hourglass runs low, a heartbeat in the last 30 s, flares at the curse.
    local k = 0.45
    if HG.state == "run" then
        local f = 1 - U.sat((HG.remain or 0) / max(1, HG.full or 180000))
        k = 0.4 + 0.5 * f * f
        if (HG.remain or 1e9) < 30000 then k = k + 0.25 * (0.5 + 0.5 * sin(G.now * 5)) end
    elseif HG.state == "empty" then
        k = 0.95 + 0.3 * sin(G.now * 7)
    else
        k = 0.55
    end
    LN.flare = LN.flare * exp(-G.dt * 0.9)
    LN.k = k + LN.flare
    PT.lineSpawn()
end

function LN.drawWorld()
    if not L.have then return end
    local sand = TX.get("sand_albedo", { wrap = "repeat" })
    local band = TX.get("sand_band", { wrap = "repeat" })
    if LN.sheet then
        pcall(wum.draw.mesh, LN.sheet, sand, nil, { 1.0, 0.82, 0.52, U.clamp(0.16 + 0.16 * LN.k, 0, 0.45) },
            { lit = false, blend = "alpha", depthWrite = false, cull = false })
    end
    if LN.ribbon then
        pcall(wum.draw.mesh, LN.ribbon, band, nil, { 1.0, 0.74, 0.36, U.clamp(0.45 + 0.8 * LN.k, 0, 1) },
            { lit = false, blend = "additive", depthWrite = false, cull = false })
        -- A second, softer pass seen through the land, so the line still reads where a ridge hides it.
        pcall(wum.draw.mesh, LN.ribbon, band, nil, { 1.0, 0.70, 0.32, U.clamp(0.06 + 0.10 * LN.k, 0, 0.2) },
            { lit = false, blend = "additive", depthWrite = false, cull = false, xray = true })
    end
end

-------------------------------------------------------------------------------------------------------------- particles
-- One pool of tables, reused. kind: 1 grain (stretched along velocity), 2 puff (billboard, grows), 3 swirl (spins).
PT.pool, PT.n, PT.cap = {}, 0, 900
for i = 1, PT.cap do PT.pool[i] = { on = false } end
PT.free = 1
function PT.spawn(kind, x, y, z, vx, vy, vz, life, size, rgb, alpha, grav, drag, grow, mode)
    local p
    for _ = 1, PT.cap do
        local q = PT.pool[PT.free]
        PT.free = PT.free % PT.cap + 1
        if not q.on then p = q; break end
    end
    if not p then return nil end
    p.on, p.kind, p.x, p.y, p.z, p.vx, p.vy, p.vz = true, kind, x, y, z, vx, vy, vz
    p.age, p.life, p.size, p.rgb, p.alpha = 0, life, size, rgb, alpha
    p.grav, p.drag, p.grow, p.mode, p.spin, p.ang = grav or 0, drag or 0, grow or 0, mode or "alpha", 0, math.random() * 6.28
    p.tx, p.ty, p.tz, p.pull, p.cap = nil, nil, nil, 0, 1
    PT.n = PT.n + 1
    return p
end

-- Grains and puffs drifting along the line near the camera's focus. The wind turns slowly.
function PT.lineSpawn()
    if LN.ns <= 0 or not G.cam then return end
    local px, py, pz = U.vx(G.cam.pos)
    local fx, fy, fz = U.vx(G.cam.fwd)
    if not (px and fx) then return end
    local cx, cz = px + fx * 260, pz + fz * 260
    local want = (8 + 26 * LN.k) * CFG.fxk.parts * G.dt
    PT.acc = (PT.acc or 0) + want
    local wind = G.now * 0.05
    local wx, wz = cos(wind), sin(wind)
    while PT.acc >= 1 do
        PT.acc = PT.acc - 1
        for _ = 1, 4 do
            local s = math.random(0, LN.ns - 1)
            local t = math.random()
            local sx = LN.segs[s * 4 + 1] + (LN.segs[s * 4 + 3] - LN.segs[s * 4 + 1]) * t
            local sz = LN.segs[s * 4 + 2] + (LN.segs[s * 4 + 4] - LN.segs[s * 4 + 2]) * t
            local ddx, ddz = sx - cx, sz - cz
            if ddx * ddx + ddz * ddz < 650 * 650 then
                local sp = U.rand(6, 16)
                if math.random() < 0.82 then
                    PT.spawn(1, sx, L.line + U.rand(-1, 4), sz, wx * sp, U.rand(0.5, 3), wz * sp, U.rand(2, 4.5),
                        U.rand(0.9, 1.8), 0xF0D29A, U.rand(0.6, 0.95), -0.6, 0.1)
                else
                    PT.spawn(2, sx, L.line + U.rand(0, 3), sz, wx * sp * 0.4, U.rand(0.3, 1), wz * sp * 0.4,
                        U.rand(3, 5), U.rand(10, 20), 0xE2C48C, U.rand(0.16, 0.28), 0, 0.2, 1.2)
                end
                break
            end
        end
    end
end

function PT.update()
    local dt = G.dt
    if dt <= 0 then return end
    for i = 1, PT.cap do
        local p = PT.pool[i]
        if p.on then
            p.age = p.age + dt
            if p.age >= p.life then
                p.on = false
                PT.n = PT.n - 1
            else
                if p.pull > 0 and p.tx then
                    -- Converge: spiral toward the target point.
                    local dx, dy, dz = p.tx - p.x, p.ty - p.y, p.tz - p.z
                    local k = p.pull * dt
                    p.vx, p.vy, p.vz = p.vx + dx * k - dz * k * 0.9, p.vy + dy * k, p.vz + dz * k + dx * k * 0.9
                end
                local d = 1 - min(1, p.drag * dt)
                p.vx, p.vy, p.vz = p.vx * d, (p.vy + p.grav * 60 * dt) * d, p.vz * d
                p.x, p.y, p.z = p.x + p.vx * dt, p.y + p.vy * dt, p.z + p.vz * dt
                p.ang = p.ang + p.spin * dt
            end
        end
    end
end

function PT.draw()
    local grain, puff, swirl = TX.get("sand_grain"), TX.get("dust_puff"), TX.get("sand_swirl")
    if not (grain and puff and swirl) then return end
    local ux, uy, uz, rx, ry, rz = 0, 1, 0, 1, 0, 0
    if G.cam then
        local fx, fy, fz = U.vx(G.cam.fwd)
        local ax, ay, az = U.vx(G.cam.up)
        if fx and ax then
            ux, uy, uz = ax, ay, az
            rx, ry, rz = fy * az - fz * ay, fz * ax - fx * az, fx * ay - fy * ax
        end
    end
    local sprite = wum.draw.sprite
    -- A grain is a grain of sand at any distance: its half-width on screen is held between 1.1 and 4.5 px (at 720p; a
    -- chip, cap 2, twice that). In the cinematics' close shots the same grains used to draw 20 to 60 px long, which read
    -- as pebbles or rice flying about; from the turn camera they were right.
    local cpx, cpy, cpz, upp = nil, nil, nil, 0
    if G.cam then
        cpx, cpy, cpz = U.vx(G.cam.pos)
        local fov = U.clamp(tonumber(G.cam.fov) or 45, 10, 120)
        upp = 2 * math.tan(fov * pi / 360) / max(1, G.sh)        -- world units per pixel, per unit of distance
    end
    local pxk = G.sh / 720
    for i = 1, PT.cap do
        local p = PT.pool[i]
        if p.on then
            local t = p.age / p.life
            local fade = U.sat(t * 6) * U.sat((1 - t) * 3)
            local a = p.alpha * fade
            if a > 0.004 then
                if p.kind == 1 then
                    local sp = sqrt(p.vx * p.vx + p.vy * p.vy + p.vz * p.vz)
                    local hw, k = p.size, 1
                    if cpx then
                        local dx, dy, dz = p.x - cpx, p.y - cpy, p.z - cpz
                        local u = sqrt(dx * dx + dy * dy + dz * dz) * upp * pxk
                        hw = U.clamp(hw, 1.1 * u, 4.5 * u * (p.cap or 1))
                        k = hw / max(1e-3, p.size)
                    end
                    if sp > 2 then
                        sprite(grain, p.x, p.y, p.z, hw, hw + sp * 0.03 * max(k, 0.45), p.vx, p.vy, p.vz, U.col(p.rgb, a), p.mode)
                    else
                        sprite(grain, p.x, p.y, p.z, hw, 0, 0, 0, 0, U.col(p.rgb, a), p.mode)
                    end
                elseif p.kind == 2 then
                    sprite(puff, p.x, p.y, p.z, p.size * (1 + p.grow * t), 0, 0, 0, 0, U.col(p.rgb, a), p.mode)
                else
                    local c, s = cos(p.ang), sin(p.ang)
                    local sz = p.size * (1 + p.grow * t)
                    sprite(swirl, p.x, p.y, p.z, sz, sz, ux * c + rx * s, uy * c + ry * s, uz * c + rz * s, U.col(p.rgb, a), p.mode)
                end
            end
        end
    end
end

-- Doom: in the last 20 s, and while the empty glass waits, sand swirls round the feet of every worm below the line.
function PT.doom()
    if not (L.have and G.w) then return end
    if not (HG.state == "empty" or (HG.state == "run" and (HG.remain or 1e9) < 20000)) then return end
    if HG.team ~= TM.active then return end
    PT.doomAcc = (PT.doomAcc or 0) + G.dt * 6 * CFG.fxk.parts
    if PT.doomAcc < 1 then return end
    PT.doomAcc = PT.doomAcc - 1
    for _, w in ipairs(G.w) do
        if w.alive and w.team == HG.team then
            local x, y, z = U.vx(w.pos)
            if x and y < L.line then
                local a = math.random() * 6.28
                local r = U.rand(8, 16)
                local p = PT.spawn(1, x + cos(a) * r, y + U.rand(0, 3), z + sin(a) * r, -sin(a) * 18, U.rand(4, 9),
                    cos(a) * 18, 1.3, U.rand(1.0, 1.6), 0xF2D49A, 0.9, -0.2, 0.4)
                if p then p.tx, p.ty, p.tz, p.pull = x, y + 4, z, 3 end
                if math.random() < 0.25 then
                    local q = PT.spawn(3, x, y + 2, z, 0, 1, 0, 1.6, 16, 0xE8C890, 0.45, 0, 0, -0.5)
                    if q then q.spin = U.rand(4, 7) end
                end
            end
        end
    end
end

-------------------------------------------------------------------------------------------------------------- 5.
-- The mound: a lumpy dome of sand (unit radius and height, scaled by the model), its own shape per worm.
function CU.buildMound(seed)
    local RINGS, SEGS = 9, 30
    local ph = {}
    for k = 1, 6 do ph[k] = U.hash(seed * 7.13 + k) * 6.28 end
    local function lump(a, t)
        return 0.11 * sin(2 * a + ph[1]) + 0.08 * sin(3 * a + ph[2]) + 0.06 * sin(5 * a + ph[3])
            + 0.05 * sin(7 * a + ph[4] + t * 3)
    end
    local P = {}
    for r = 0, RINGS + 1 do
        local t = min(r / RINGS, 1)
        for s = 0, SEGS do
            local a = s / SEGS * 2 * pi
            local l = lump(a, t)
            local rad, y
            if r <= RINGS then
                rad = (0.18 + 0.82 * sin(t * pi / 2)) * (1 + l)
                if r == 0 then rad = 0.12 * (1 + l) end
                y = (cos(t * pi / 2) ^ 1.5) * (1 + 0.6 * l + 0.12 * sin(4 * a + ph[5])) + 0.02
            else
                rad = 1.14 * (1 + l)
                y = -0.9
            end
            P[#P + 1] = { cos(a) * rad, y, sin(a) * rad, s / SEGS * 5, t * 1.6, t, a }
        end
    end
    local row = SEGS + 1
    local idx = {}
    local nrm = {}
    for i = 1, #P do nrm[i] = { 0, 0, 0 } end
    for r = 0, RINGS do
        for s = 0, SEGS - 1 do
            local a = r * row + s + 1
            local b, c, d = a + 1, a + row, a + row + 1
            for _, tri in ipairs({ { a, b, c }, { b, d, c } }) do
                local p1, p2, p3 = P[tri[1]], P[tri[2]], P[tri[3]]
                local ux, uy, uz = p2[1] - p1[1], p2[2] - p1[2], p2[3] - p1[3]
                local vx, vy, vz = p3[1] - p1[1], p3[2] - p1[2], p3[3] - p1[3]
                local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
                for _, k in ipairs(tri) do
                    local q = nrm[k]
                    q[1], q[2], q[3] = q[1] + nx, q[2] + ny, q[3] + nz
                end
                idx[#idx + 1], idx[#idx + 2], idx[#idx + 3] = tri[1], tri[2], tri[3]
            end
        end
    end
    -- The seam column (s = 0 and s = SEGS) shares its normal.
    for r = 0, RINGS + 1 do
        local a, b = nrm[r * row + 1], nrm[r * row + row]
        local x, y, z = a[1] + b[1], a[2] + b[2], a[3] + b[3]
        a[1], a[2], a[3], b[1], b[2], b[3] = x, y, z, x, y, z
    end
    local v = {}
    for i = 1, #P do
        local p, q = P[i], nrm[i]
        local o = (i - 1) * 12
        local speck = 0.9 + 0.2 * U.hash(seed + i * 1.7)
        local shade = (p[6] >= 1 and 0.62 or (0.78 + 0.22 * (1 - p[6]))) * speck
        v[o + 1], v[o + 2], v[o + 3] = p[1], p[2], p[3]
        v[o + 4], v[o + 5], v[o + 6] = q[1], q[2], q[3]
        v[o + 7], v[o + 8] = p[4], p[5]
        v[o + 9], v[o + 10], v[o + 11], v[o + 12] = 0.98 * shade, 0.84 * shade, 0.62 * shade, 1
    end
    local ok, h = pcall(wum.draw.newMesh, v, idx, "pntc")
    if ok and h then return h end
    U.warn("sandtide: mound mesh: " .. tostring(h))
    return nil
end

function CU.reset()
    for slot, c in pairs(CU.w) do
        if c.mesh then pcall(wum.draw.freeMesh, c.mesh) end
        Petrify.setWorm(slot, 0)
        CU.w[slot] = nil
    end
    CU.n = 0
end

-- The curse: one record per cursed worm, in tour order. `live` false = straight to the final state.
function CU.begin(c, live)
    -- Curses accumulate: a team's later curse (hungry sands) or another team's adds records, it does not reset them.
    for k, slot in ipairs(c.slots) do
        local old = CU.w[slot]
        if old and old.mesh then pcall(wum.draw.freeMesh, old.mesh) end
        local w = G.byslot[slot]
        local x, y, z = nil, nil, nil
        if w then x, y, z = U.vx(w.pos) end
        local rec = { slot = slot, k = k - 1, seed = slot * 3.7 + (c.tick % 97) * 0.13, level = 0, mound = 0,
                      dz = 0, x = x, y = y, z = z, yaw = w and tonumber(w.yaw) or 0, name = w and w.name or ("Worm " .. slot),
                      team = w and tonumber(w.team) or 0, alive = w and w.alive or false, ev = {},
                      mat = {}, crumble = nil, final = not live, up = { 0, 1, 0 } }
        if not live then rec.level, rec.mound = 1, 1 end
        CU.ground(rec)
        CU.w[slot] = rec
    end
    CU.n = 0
    for _ in pairs(CU.w) do CU.n = CU.n + 1 end
end

-- The ground's normal under the worm (tilts the mound on slopes, half way, so it never leans over).
function CU.ground(rec)
    if not (rec.x and wum.game.landRay) then return end
    local ok, t, nx, ny, nz = pcall(wum.game.landRay, rec.x, rec.y + 25, rec.z, rec.x, rec.y - 30, rec.z)
    if ok and type(t) == "number" and ny and ny > 0.3 then
        local ux, uy, uz = nx * 0.55, ny * 0.55 + 0.45, nz * 0.55
        local l = sqrt(ux * ux + uy * uy + uz * uz)
        rec.up = { ux / l, uy / l, uz / l }
        rec.gy = rec.y + 25 + t * -55
    end
end

-- A column-major model matrix: up axis `u`, facing `yaw`, scale, position. Written into `m` (no allocation).
function CU.matrix(m, px, py, pz, u, yaw, sx, sy, sz)
    local fx, fz = sin(yaw), cos(yaw)
    local Yx, Yy, Yz = u[1], u[2], u[3]
    local Xx, Xy, Xz = Yy * fz - Yz * 0, Yz * fx - Yx * fz, Yx * 0 - Yy * fx
    local l = sqrt(Xx * Xx + Xy * Xy + Xz * Xz)
    if l < 1e-4 then Xx, Xy, Xz, l = 1, 0, 0, 1 end
    Xx, Xy, Xz = Xx / l, Xy / l, Xz / l
    local Zx, Zy, Zz = Xy * Yz - Xz * Yy, Xz * Yx - Xx * Yz, Xx * Yy - Xy * Yx
    m[1], m[2], m[3], m[4] = Xx * sx, Xy * sx, Xz * sx, 0
    m[5], m[6], m[7], m[8] = Yx * sy, Yy * sy, Yz * sy, 0
    m[9], m[10], m[11], m[12] = Zx * sz, Zy * sz, Zz * sz, 0
    m[13], m[14], m[15], m[16] = px, py, pz, 1
    return m
end

-- Every frame: positions (pinned, but the snapshot is the truth), the dissolve under water, the crumble on death,
-- and the petrify driver's slot.
function CU.update()
    CU.water()
    if not C then return end
    local water = G.m and tonumber(G.m.waterLevel) or -1e9
    -- Mounds are built one per frame (a build is a few tens of thousands of instructions).
    for _, rec in pairs(CU.w) do
        if not rec.meshTried then
            rec.meshTried = true
            rec.mesh = CU.buildMound(rec.seed)
            break
        end
    end
    for slot, rec in pairs(CU.w) do
        local w = G.byslot[slot]
        -- a freed worm walks out of its mound: the mound (and the stone left in it) stays where it was
        if w and not BRK.freed[slot] then
            local x, y, z = U.vx(w.pos)
            if x then
                if not rec.x then rec.x, rec.y, rec.z = x, y, z; CU.ground(rec)
                else
                    local k = 1 - exp(-G.dt * 12)
                    rec.x, rec.y, rec.z = rec.x + (x - rec.x) * k, rec.y + (y - rec.y) * k, rec.z + (z - rec.z) * k
                end
            end
            rec.yaw = tonumber(w.yaw) or rec.yaw
            rec.name = w.name or rec.name
        end
        local alive = w and w.alive == true
        local under = rec.y and (water - rec.y) or -1e9    -- the water over the worm's feet
        if rec.alive and not alive and rec.mound > 0.05 and not rec.crumble then
            rec.crumble = G.now
            if under > -4 then
                -- Drowned: the engine's drown sequence takes the worm, and the rest of the cast comes off it as it
                -- goes under (the cast stays drawn, dissolving, for CU.LINGER s).
                rec.drown = G.now
                if not rec.wash then rec.wash = G.now end
                PT.wash(rec, water, 1.3)
                AU.play("sand_grind", 0.85, 0.62, { x = rec.x, y = rec.y, z = rec.z })
            else
                PT.burst(rec, 0.5)
            end
        end
        rec.alive = alive
        -- The water reaching the worm: the cast crumbles and floats off from the water line up, before the engine's
        -- drown sequence (the water drowns a worm some 7 to 14 units over its feet: measured, alive at +6.2, drowned
        -- at +14.2). The wash beat (a burst of floating sand, a sound, a short camera shot when it comes with the
        -- water rising) plays once, then grains keep floating off while the cast is in the water.
        if not rec.wash and rec.mound > 0.05 and under > -1 and rec.final then
            rec.wash = G.now
            PT.wash(rec, water, 1)
            AU.play("sand_grind", 0.85, 0.72, { x = rec.x, y = rec.y, z = rec.z })
            AU.play("dust_burst", 0.8, 0.7)
            if G.now - (CU.waterAt or -100) < 4 then DIR.washStart(rec) end
            U.log(string.format("sandtide: the water reaches %s (%.1f over its feet)", tostring(rec.name), under))
        end
        local target = rec.y and U.sat((under + 1) / 8) or 0
        if rec.drown then target = max(target, U.sat((G.now - rec.drown) / (CU.LINGER - 0.3))) end
        if target > rec.dz then rec.dz = min(target, rec.dz + G.dt * 1.1) else rec.dz = max(target, rec.dz - G.dt * 0.3) end
        if rec.wash and rec.dz < 0.98 and under > -2 and (alive or rec.drown) then
            rec.washAcc = (rec.washAcc or 0) + G.dt * (rec.drown and 60 or 26) * CFG.fxk.parts
            while rec.washAcc >= 1 do
                rec.washAcc = rec.washAcc - 1
                PT.floatOff(rec, water)
            end
        end
        if rec.final then rec.level, rec.mound = 1, max(rec.mound, rec.crumble and 0 or 1) end
        local linger = rec.drown and (rec.drown + CU.LINGER) or nil
        local shown = alive or (linger ~= nil and G.now < linger)
        local lv, dzv = shown and rec.level or 0, rec.dz
        local fr = BRK.freed[slot]
        if fr then
            -- the tail torn off: the cast drops to a thin crust at the stump and dissolves over 2 s
            if fr.tearT then
                local e = (G.now - fr.tearT) / 2
                if e >= 1 then lv = 0 else lv, dzv = min(lv, 0.18), max(dzv, e) end
            elseif fr.late then lv = 0 end
        end
        Petrify.setWorm(slot, lv, rec.seed, dzv, linger)
    end
end
CU.LINGER = 1.8

-- Notes when the water level last moved (the wash shot plays only with the water rising, not for a worm cursed at
-- the shore).
function CU.water()
    local wl = G.m and tonumber(G.m.waterLevel)
    if not wl then return end
    if CU.lastWater and abs(wl - CU.lastWater) > 0.05 then CU.waterAt = G.now end
    CU.lastWater = wl
end

function CU.drawWorld()
    if not C then return end
    local sand = TX.get("sand_albedo", { wrap = "repeat" })
    for _, rec in pairs(CU.w) do
        if rec.mesh and rec.x and rec.mound > 0.01 then
            local g = rec.mound
            local fadeA = 1
            local sy = g
            if rec.crumble then
                local t = (G.now - rec.crumble) / 1.4
                sy = g * (1 - 0.8 * U.smooth(t))
                fadeA = 1 - U.smooth(t)
            end
            fadeA = fadeA * (1 - rec.dz * 0.85)
            if fadeA > 0.01 then
                local gy = (rec.gy or rec.y) - 0.6 - rec.dz * 3
                -- A low, wide mound (3.4 high): the cast above it, from the mound up to the waist (the petrify
                -- effect's waist, 11.5), is what reads as the worm turning to sand, so the mound must not hide it.
                local m = CU.matrix(rec.mat, rec.x, gy, rec.z, rec.up, rec.yaw, 14.5 * g, 3.4 * sy, 14.5 * g)
                local opaque = fadeA > 0.98
                pcall(wum.draw.mesh, rec.mesh, sand, m, { 1, 1, 1, fadeA },
                    { lit = true, ambient = 0.55, cull = false, depthWrite = opaque, blend = "alpha" })
            end
        end
    end
end

-- A burst: grains thrown out under gravity and dust rolling out low. strength 0..1.
function PT.burst(rec, strength)
    if not rec.x then return end
    local k = CFG.fxk.parts * strength
    local x, y, z = rec.x, (rec.gy or rec.y) + 2, rec.z
    for _ = 1, floor(60 * k) do
        local a = math.random() * 6.28
        local sp = U.rand(25, 70)
        PT.spawn(1, x + cos(a) * 6, y + U.rand(0, 4), z + sin(a) * 6, cos(a) * sp, U.rand(30, 85), sin(a) * sp,
            U.rand(1.1, 2.0), U.rand(0.5, 1.1), 0xEED09A, 0.95, -2.2, 0.35)
    end
    for _ = 1, floor(26 * k) do
        local a = math.random() * 6.28
        local sp = U.rand(10, 34)
        PT.spawn(2, x + cos(a) * 8, y + U.rand(-1, 6), z + sin(a) * 8, cos(a) * sp, U.rand(2, 12), sin(a) * sp,
            U.rand(1.6, 3.0), U.rand(7, 13), 0xD8B987, U.rand(0.35, 0.6), 0.02, 0.9, 1.7)
    end
end

-- The wash: sand lifting off the cast where the water meets it, floating up and out, a slick of sand spreading on
-- the surface, and a few swirls rising. strength 0..1.5.
function PT.wash(rec, water, strength)
    if not rec.x then return end
    local k = CFG.fxk.parts * strength
    local x, z = rec.x, rec.z
    local wy = min(max(water, rec.y), rec.y + 11)
    for _ = 1, floor(70 * k) do
        local a = math.random() * 6.28
        local r = U.rand(3, 7)
        local sp = U.rand(6, 26)
        PT.spawn(1, x + cos(a) * r, wy + U.rand(-1, 6), z + sin(a) * r, cos(a) * sp, U.rand(6, 24), sin(a) * sp,
            U.rand(1.4, 2.6), U.rand(0.8, 1.6), 0xF2D6A0, 0.95, 0.04, 0.7)
    end
    for _ = 1, floor(18 * k) do
        local a = math.random() * 6.28
        local sp = U.rand(4, 14)
        PT.spawn(2, x + cos(a) * 6, wy + U.rand(0, 1.5), z + sin(a) * 6, cos(a) * sp, U.rand(0, 1.5), sin(a) * sp,
            U.rand(2.4, 3.6), U.rand(8, 14), 0xDCC08C, U.rand(0.35, 0.55), 0, 0.5, 2.2)
    end
    for i = 1, max(1, floor(3 * k)) do
        local q = PT.spawn(3, x, wy + 2 + i * 3, z, 0, U.rand(4, 8), 0, 1.8, 18 - i * 3, 0xE8C890, 0.5, 0.02, 0.3, -0.4)
        if q then q.spin = (i % 2 == 0 and -1 or 1) * U.rand(4, 7) end
    end
end

-- One grain coming off the cast at the water line and floating away.
function PT.floatOff(rec, water)
    if not rec.x then return end
    local a = math.random() * 6.28
    local r = U.rand(3.5, 6)
    local y = min(max(water, rec.y), rec.y + 11.5) + U.rand(-1, 1.5)
    local sp = U.rand(3, 11)
    if math.random() < 0.85 then
        PT.spawn(1, rec.x + cos(a) * r, y, rec.z + sin(a) * r, cos(a) * sp, U.rand(3, 10), sin(a) * sp,
            U.rand(1.2, 2.2), U.rand(0.7, 1.4), 0xEED29C, 0.9, 0.03, 0.6)
    else
        PT.spawn(2, rec.x + cos(a) * r, y, rec.z + sin(a) * r, cos(a) * sp * 0.5, U.rand(0.5, 2), sin(a) * sp * 0.5,
            U.rand(1.8, 3), U.rand(5, 9), 0xDCC08C, U.rand(0.25, 0.4), 0, 0.5, 1.6)
    end
end

-- Swirls converge on a worm before the cast creeps up it.
function PT.converge(rec)
    if not rec.x then return end
    local k = CFG.fxk.parts
    local x, y, z = rec.x, rec.y, rec.z
    for _ = 1, floor(70 * k) do
        local a = math.random() * 6.28
        local r = U.rand(28, 55)
        local p = PT.spawn(1, x + cos(a) * r, y + U.rand(-2, 22), z + sin(a) * r, -sin(a) * 30, U.rand(-4, 4),
            cos(a) * 30, U.rand(1.4, 2.0), U.rand(0.7, 1.3), 0xF4D8A2, 0.9, 0, 1.1)
        if p then p.tx, p.ty, p.tz, p.pull = x, y + 3, z, 5 end
    end
    for i = 1, max(1, floor(4 * k)) do
        local p = PT.spawn(3, x, y + 3 + i * 2.5, z, 0, 0.5, 0, 1.9, 22 - i * 3, 0xE6C892, 0.55, 0, 0, -0.75)
        if p then p.spin = (i % 2 == 0 and -1 or 1) * U.rand(5, 8) end
    end
end

-------------------------------------------------------------------------------------------------------------- 6.
-- The director. Timeline in hold ticks T (50 per second) from melange.turnHold:
--   [0, intro)                         wide shot, rumble, the line flares
--   [intro + k*per, intro + (k+1)*per) worm k: dolly to a low 3/4 shot, swirls converge, the cast creeps (2 s), the
--                                      mound bursts up, dust, shake, crunch; the name caption
--   [intro + n*per, holdTicks)         back to the game camera
-- Without the camera tour the same timeline plays the effects and captions. Any error ends the override.
DIR.spec = { pos = { x = 0, y = 0, z = 0 }, target = { x = 0, y = 0, z = 0 }, fov = 45, frames = 3 }

-- The owner check of the tour's sound beds.
function DIR.tourActive() return DIR.active == true end

function DIR.reset()
    if DIR.cam then pcall(wum.render.cameraOverride, nil) end
    DIR.rel, DIR.wash, DIR.planCo, DIR.planned, DIR.wipe = nil, nil, nil, {}, 0
    DIR.active, DIR.mode, DIR.cam, DIR.c, DIR.h, DIR.T, DIR.seg, DIR.shots = false, nil, false, nil, nil, 0, -2, {}
    DIR.pose, DIR.from, DIR.letter, DIR.shake, DIR.waitAt, DIR.camOff = nil, nil, 0, 0, nil, false
    DIR.lastTick, DIR.frac, DIR.busyAt = nil, 0, nil
    AU.stop("drone"); AU.stop("tourwind")
end

function DIR.abort(why)
    U.warn("sandtide: tour stopped: " .. tostring(why))
    if DIR.cam then pcall(wum.render.cameraOverride, nil) end
    DIR.cam = false
    DIR.camOff = true
    DIR.wipe = 0
    DIR.rel, DIR.wash, DIR.planCo = nil, nil, nil
    for _, rec in pairs(CU.w) do rec.final = true end
    DIR.active = false
    AU.stop("drone"); AU.stop("tourwind")
end

function DIR.curse(c, live)
    if not live then return end
    if c.status == "spared" then
        AU.play("rumble", 0.75, 1.2)
        BAN.show("THE SANDS SPARE YOU", "no worm stood below the line", COLS.sand, 4, HG.beatLeft())
        return
    end
    if #c.slots == 0 then return end
    LN.flare = 1.2
    if c.status ~= "ok" or (c.holdTicks or 0) <= 0 then
        DIR.start(c, nil, "quick")
        return
    end
    DIR.c, DIR.waitAt = c, G.now
    -- The hold usually starts within a tick or two of the curse. If it already did, start now.
    if HOLD and HOLD.tick >= c.tick and HOLD.tick - c.tick < 600 then DIR.start(c, HOLD, "tour") end
end

function DIR.hold(h)
    -- only a curse still waiting for its hold (DIR.waitAt): a later hold (a break-out's, another mod's) never replays it
    if DIR.c and DIR.waitAt and not DIR.active and not BRK.showing() and h.tick >= DIR.c.tick then DIR.start(DIR.c, h, "tour") end
end

function DIR.holdEnd()
    if DIR.active and DIR.mode == "tour" then
        DIR.finish()
    end
end

function DIR.start(c, h, mode)
    if (DIR.rel or DIR.wash) and DIR.cam then pcall(wum.render.cameraOverride, nil); DIR.cam = false end
    DIR.rel, DIR.wash = nil, nil
    DIR.active, DIR.mode, DIR.c, DIR.h, DIR.waitAt = true, mode, c, h, nil
    DIR.T, DIR.seg, DIR.shots, DIR.t0 = 0, -2, {}, G.now
    DIR.from, DIR.pose, DIR.outFrom, DIR.cur, DIR.segCut, DIR.outCut, DIR.wipe = nil, nil, nil, nil, false, false, 0
    DIR.busyAt, DIR.ts0 = nil, HG.ts
    DIR.n = #c.slots
    DIR.total = mode == "tour" and c.holdTicks or (60 + DIR.n * 40 + 150)
    -- Tick sync: the client's tick and the hold's tick are the same clock when they agree at the start.
    DIR.useTick = h and G.tick - h.tick >= -5 and G.tick - h.tick < 40
    DIR.base = h and (DIR.useTick and h.tick or nil)
    DIR.frac, DIR.lastTick = 0, G.tick
    DIR.camOff = not (CFG.tour and mode == "tour" and wum.render.cameraOverride)
    -- Every stop is chosen ahead, over the intro's frames (the land-ray budget is per frame), so a stop can afford
    -- dense sight rays; a stop not planned in time is chosen on the spot.
    DIR.planned, DIR.planCo, DIR.planRays = {}, nil, 0
    if not DIR.camOff then
        DIR.planCo = coroutine.create(function()
            for _, slot in ipairs(c.slots) do
                local rec = CU.w[slot]
                if rec and rec.x then DIR.planned[slot] = DIR.shot(rec) or false end
            end
        end)
    end
    AU.play("rumble", 1)
    -- The tour's two beds, for the tour only: DIR.finish, DIR.abort and DIR.reset stop them, and AU.sweep stops them
    -- when the director is no longer active or the hold has run its length (plus 2 s).
    local bedSec = DIR.total / 50 + 2
    AU.loop("drone", "drone_loop", 1, 1, bedSec, DIR.tourActive)
    AU.loop("tourwind", "wind_loop", 1, 0.8, bedSec, DIR.tourActive)
    DIR.shake = 0.5
    local n = DIR.n
    -- The title waits for the hourglass's strike beat, which plays over the opening of the tour.
    local wait = HG.beatLeft()
    BAN.show(c.again and "THE SANDS ARE HUNGRY" or "THE HOURGLASS IS EMPTY",
        n == 1 and "one worm is claimed by the sands" or (n .. " worms are claimed by the sands"),
        COLS.sand, max(1.8, (mode == "tour" and (c.intro / 50 + 1.4) or 3) - wait * 0.5), wait)
    U.log(string.format("sandtide: tour %s, %d worms, %.0f ticks, camera %s, tick sync %s", mode, n, DIR.total,
        DIR.camOff and "off" or "on", tostring(DIR.useTick)))
end

-- The end of the tour. The game's camera underneath is still the last turn's until the next turn starts (a frame or
-- more after the hold ends), so releasing the override at once flashed that old view before the "Ready?" intro.
-- Instead the outro closes on a sand wipe, the last pose is held under it until the game's camera has moved to the
-- new turn (or 1.2 s), and only then is the override released and the wipe lifted.
function DIR.finish()
    for _, rec in pairs(CU.w) do rec.final = true end
    DIR.active, DIR.planCo = false, nil
    AU.stop("drone"); AU.stop("tourwind")
    if DIR.cam and DIR.pose then
        local gx, gy, gz = nil, nil, nil
        if G.gcam then gx, gy, gz = U.vx(G.gcam.pos) end
        -- `ts` is the turn count when the tour began (see BRK.finish: one taken here can already be the next turn's)
        DIR.rel = { at = G.now, ts = DIR.ts0 or HG.ts, pose = DIR.pose, w = DIR.wipe or 0, gx = gx, gy = gy, gz = gz }
    else
        DIR.wipe = 0
        if DIR.cam then pcall(wum.render.cameraOverride, nil) end
        DIR.cam = false
    end
    U.log("sandtide: tour done")
end

function DIR.release()
    local r = DIR.rel
    if not r.out then
        r.w = min(1, r.w + G.dt / 0.15)
        DIR.wipe = r.w
        DIR.applyPose(r.pose, true)
        if HG.ts ~= r.ts and not r.tsAt then r.tsAt = G.now end
        local moved = false
        if r.gx and G.gcam then
            local x, y, z = U.vx(G.gcam.pos)
            if x then moved = (x - r.gx) ^ 2 + (y - r.gy) ^ 2 + (z - r.gz) ^ 2 > 60 * 60 end
        end
        if r.w >= 1 and ((r.tsAt and G.now - r.tsAt > 0.12) or moved or G.now - r.at > 1.2) then
            if DIR.cam then pcall(wum.render.cameraOverride, nil) end
            DIR.cam = false
            r.out = G.now
            U.log(string.format("sandtide: camera handed back after %.2f s (%s)", G.now - r.at,
                (r.tsAt and "turn started") or (moved and "game camera moved") or "timeout"))
        end
    else
        local e = (G.now - r.out) / 0.4
        DIR.wipe = 1 - U.smooth(e)
        if e >= 1 then DIR.rel, DIR.wipe = nil, 0 end
    end
end

-- The camera pose for one worm: a low three-quarter view, picked by what the eye would actually see.
--
-- The land ray only answers for one line, and a shot is a frustum: a roof slab just above the line to the worm's
-- chest filled most of one shot in the first in-game runs, and the land ray does not see worms at all, so another
-- worm's head sat in the foreground of others. So every candidate eye is scored by
--   * sight: the share of land rays that reach the worm's feet, waist, head, hat, shoulders and the mound's rim;
--   * worms: the other worms that stand in or next to that line (angular overlap, the nearer the worse, and a worm
--     the eye would sit inside);
--   * a taste for the low three-quarter front view.
-- A coarse pass (one ray per eye) ranks the candidates, a fine pass re-scores the best few, and when nothing at the
-- normal distance sees the worm well (a cave, an overhang), closer rings are tried. About 100 rays of the frame's
-- 256 at most, once per worm.
DIR.RING = { { d = 88, hs = { 16, 30, 46 }, offs = { 35, -35, 70, -70, 0, 110, -110, 145, -145, 180 } },
             { d = 52, hs = { 12, 26 }, offs = { 35, -35, 70, -70, 0, 110, -110, 145, -145, 180 } },
             { d = 32, hs = { 9, 18 }, offs = { 35, -35, 70, -70, 0, 110, -110, 180 } } }
DIR.rays = 0

-- One land ray; true when clear, false (and the hit fraction) when it hits, nil when unknown (the frame's budget
-- is spent). Inside the stop planner (DIR.planCo) a spent budget waits for the next frame instead, and the planner
-- yields every 40 rays to stay inside the callback's instruction budget.
function DIR.ray(x0, y0, z0, x1, y1, z1)
    DIR.rays = DIR.rays + 1
    local co = coroutine.running()
    local inPlan = co ~= nil and (co == DIR.planCo or co == BRK.co)
    if inPlan then
        DIR.planRays = (DIR.planRays or 0) + 1
        if DIR.planRays % 40 == 0 then coroutine.yield() end
    end
    for _ = 1, 4 do
        local ok, t, why = pcall(wum.game.landRay, x0, y0, z0, x1, y1, z1)
        if not ok then return nil end
        if t ~= nil then return false, t end
        if why == nil then return true end
        if why ~= "budget" or not inPlan then return nil end
        coroutine.yield()
    end
    return nil
end

-- The share of the worm an eye sees through the land. `pts` is a list of {across, up} points on the figure (across
-- the view in the ground plane, up from the feet): DIR.ptsOne (the waist), DIR.ptsQuick (the mid-shot check) or
-- DIR.ptsFull. The full set is a fan over the whole figure, three columns wide (a thin post a few units wide that
-- hid a worm for 1.5 s in round 3 slipped between the old 8 rays, which had a single centre column).
function DIR.sight(ex, ey, ez, rec, pts)
    if not wum.game.landRay then return 1 end
    local x, y, z = rec.x, rec.y, rec.z
    local dx, dz = x - ex, z - ez
    local l = sqrt(dx * dx + dz * dz)
    if l < 1e-3 then l = 1 end
    local ax, az = -dz / l, dx / l       -- across the view, in the ground plane
    pts = pts or DIR.ptsOne
    local clear, n = 0, 0
    for i = 1, #pts do
        local p = pts[i]
        local r = DIR.ray(ex, ey, ez, x + ax * p[1], y + p[2], z + az * p[1])
        n = n + 1
        if r == true then clear = clear + 1 elseif r == nil then clear = clear + 0.5 end
    end
    return clear / n
end
-- Shins (a ray to the feet themselves grazes the ground and answers either way), waist, chest, head and hat in the
-- centre column; the waist, chest and hat brim 4 units to either side; the mound's rim on both sides.
DIR.ptsOne = { { 0, 8 } }
DIR.ptsQuick = { { 0, 8 }, { 0, 15 }, { 0, 21 }, { -4, 12 }, { 4, 12 } }
DIR.ptsFull = { { 0, 4 }, { 0, 8 }, { 0, 12 }, { 0, 16 }, { 0, 21 }, { -4, 8 }, { 4, 8 }, { -4, 15 }, { 4, 15 },
                { -3, 21 }, { 3, 21 }, { -11, 6 }, { 11, 6 } }

-- The near field: a prop right in front of the lens (a post, a fence) covers a large part of the frame without
-- crossing the rays to the worm. Rays from the eye to the frame around the worm (24 units to each side at the waist,
-- 14 to each side above the hat) that hit land in the first 70 % of their way cost 0.3 each.
DIR.ptsFrame = { { -24, 10 }, { 24, 10 }, { -14, 26 }, { 14, 26 } }
function DIR.frameBlock(ex, ey, ez, rec)
    if not wum.game.landRay then return 0 end
    local dx, dz = rec.x - ex, rec.z - ez
    local l = sqrt(dx * dx + dz * dz)
    if l < 1e-3 then l = 1 end
    local ax, az = -dz / l, dx / l
    local pen = 0
    for _, p in ipairs(DIR.ptsFrame) do
        local r, t = DIR.ray(ex, ey, ez, rec.x + ax * p[1], rec.y + p[2], rec.z + az * p[1])
        if r == false and t and t < 0.7 then pen = pen + 0.3 end
    end
    return pen
end

-- The mid-shot check: is the worm still seen from this eye, with nothing in front of the lens?
function DIR.stillSees(ex, ey, ez, rec)
    local vis = DIR.sight(ex, ey, ez, rec, DIR.ptsQuick)
    local fb = DIR.frameBlock(ex, ey, ez, rec)
    return vis >= 0.6 and fb < 0.5, vis, fb
end

-- How close the ground runs under the line of sight: a plateau edge a few units under it hides the worm's legs and
-- the mound behind its own horizon, and the eye then sees mostly that plateau (measured in game: a ledge 10 units
-- under a stop filled the lower half of the frame). Vertical probes at four points along the line; each one with
-- less than 10 units of air under the line costs up to 0.35.
DIR.CLEAR_F = { 0.2, 0.4, 0.6, 0.8 }
function DIR.clearance(ex, ey, ez, rec)
    if not wum.game.landRay then return 0 end
    local tx, ty, tz = rec.x, rec.y + 9, rec.z
    local pen = 0
    for _, f in ipairs(DIR.CLEAR_F) do
        local px, py, pz = ex + (tx - ex) * f, ey + (ty - ey) * f, ez + (tz - ez) * f
        DIR.rays = DIR.rays + 1
        local ok, t = pcall(wum.game.landRay, px, py + 30, pz, px, py - 30, pz)
        if ok and type(t) == "number" then
            local air = 30 - t * 60     -- the line's height over the land there (negative: the ray hit anyway)
            if air < 10 then pen = pen + 0.35 * U.sat((10 - air) / 10) end
        end
    end
    return pen
end

-- Other worms in the way of an eye looking at the worm: 0 when none, about 1 for one worm squarely in front of it,
-- more for one the eye would sit inside. Worms behind the target do not count.
function DIR.wormBlock(ex, ey, ez, rec)
    local tx, ty, tz = rec.x, rec.y + 9, rec.z
    local vx, vy, vz = tx - ex, ty - ey, tz - ez
    local L = sqrt(vx * vx + vy * vy + vz * vz)
    if L < 1 then return 0 end
    vx, vy, vz = vx / L, vy / L, vz / L
    local pen = 0
    for slot, w in pairs(G.byslot) do
        if slot ~= rec.slot and w.alive == true then
            local wx, wy, wz = U.vx(w.pos)
            if wx then
                local px, py, pz = wx - ex, wy + 9 - ey, wz - ez
                local dist = sqrt(px * px + py * py + pz * pz)
                local along = px * vx + py * vy + pz * vz
                if dist < 24 then
                    pen = pen + 1.5
                elseif along > 0 and along < L - 3 then
                    local ox, oy, oz = px - along * vx, py - along * vy, pz - along * vz
                    local off = sqrt(ox * ox + oy * oy + oz * oz)
                    -- Angular overlap: that worm's silhouette (radius 12 with the hat) against the target's (10).
                    local tanOff = off / along
                    local r = 12 / along + 10 / L
                    if tanOff < r then pen = pen + (1 - tanOff / r) * U.sat((L - along) / 30) end
                end
            end
        end
    end
    return pen
end

function DIR.shot(rec)
    if not rec.x then return nil end
    local tx, ty, tz = rec.x, rec.y + 11, rec.z
    local yaw = rec.yaw or 0
    DIR.rays = 0
    local best, bestScore
    local cands, fine = {}, {}
    local function score(c, vis)
        -- Sight weighs most; a foreground worm costs about as much as losing the whole figure.
        return vis * 2 - c.pen * 1.6 + 0.35 * (1 - abs(c.off) / 180 * 0.6 - U.sat((c.h - 9) / 40) * 0.3)
    end
    for ri, ring in ipairs(DIR.RING) do
        -- Coarse: every eye of the ring, by its waist ray and the worms in the way.
        for i = 1, #cands do cands[i] = nil end
        for _, off in ipairs(ring.offs) do
            for _, h in ipairs(ring.hs) do
                local a = yaw + off * pi / 180
                local ex, ey, ez = tx + sin(a) * ring.d, ty + h, tz + cos(a) * ring.d
                local c = { a = a, h = h, d = ring.d, off = off, ex = ex, ey = ey, ez = ez }
                c.pen = DIR.wormBlock(ex, ey, ez, rec)
                c.vis = DIR.sight(ex, ey, ez, rec, DIR.ptsOne)
                c.s = score(c, c.vis)
                cands[#cands + 1] = c
            end
        end
        table.sort(cands, function(p, q) return p.s > q.s end)
        -- Fine: the whole figure, the near field and the ground under the line of sight for the best few.
        for i = 1, min(6, #cands) do
            local c = cands[i]
            if c.vis > 0 then
                c.vis = DIR.sight(c.ex, c.ey, c.ez, rec, DIR.ptsFull)
                c.pen = c.pen + DIR.clearance(c.ex, c.ey, c.ez, rec) + DIR.frameBlock(c.ex, c.ey, c.ez, rec)
                c.s = score(c, c.vis)
                fine[#fine + 1] = c
            end
            if not best or c.s > bestScore then best, bestScore = c, c.s end
        end
        -- Good enough at this distance: a mostly visible worm with nothing in front of it.
        if best and best.vis >= 0.75 and best.pen < 0.3 then break end
        if ri == #DIR.RING or DIR.rays > 600 then break end
    end
    if not best then best = { a = yaw + 0.6, h = 30, d = 70, off = 35, vis = 0, pen = 0 } end
    -- Fallbacks for the mid-shot check: the next best fine-scored eyes from another direction or height.
    table.sort(fine, function(p, q) return p.s > q.s end)
    best.alts = {}
    for _, c in ipairs(fine) do
        if c ~= best and #best.alts < 3 and c.vis >= 0.6 and (abs(c.off - best.off) >= 30 or c.h ~= best.h or c.d ~= best.d) then
            c.side, c.d0, c.tx, c.ty, c.tz = 0, 1.0, tx, ty, tz
            best.alts[#best.alts + 1] = c
        end
    end
    best.side = best.off >= 0 and 1 or -1
    if best.off == 0 then best.side = 1 end
    best.tx, best.ty, best.tz = tx, ty, tz
    -- The stop itself: the dolly starts 10 % further out and swings 12 degrees round the worm. Each end gets a waist
    -- ray; a blocked swing turns the other way or stays put, a blocked start begins at the stop.
    local function endClear(a, d, h)
        return DIR.ray(tx + sin(a) * d, ty + h, tz + cos(a) * d, tx, ty - 3, tz) ~= false
    end
    best.d0 = endClear(best.a, best.d * 1.1, best.h) and 1.1 or 1.0
    local sw = 12 * pi / 180
    if not endClear(best.a + best.side * sw, best.d * 0.94, best.h * 0.9) then
        if endClear(best.a - best.side * sw, best.d * 0.94, best.h * 0.9) then best.side = -best.side else best.side = 0 end
    end
    U.log(string.format("sandtide: shot for %s: off %d, h %d, d %d, sight %.2f, worms+frame %.2f, swing %d, %d alts, %d rays",
        tostring(rec.name), best.off, best.h, best.d, best.vis, best.pen, best.side, #best.alts, DIR.rays))
    return best
end

-- The wide shot over every cursed worm, from the game camera's side.
function DIR.wide()
    local sx, sy, sz, n = 0, 0, 0, 0
    -- Only this curse's worms (earlier curses' stay where they are).
    local only = {}
    for _, sl in ipairs(DIR.c and DIR.c.slots or {}) do only[sl] = true end
    local all = next(only) == nil
    for slot, rec in pairs(CU.w) do
        if rec.x and (all or only[slot]) then sx, sy, sz, n = sx + rec.x, sy + rec.y, sz + rec.z, n + 1 end
    end
    if n == 0 then return nil end
    sx, sy, sz = sx / n, sy / n, sz / n
    local spread = 0
    for slot, rec in pairs(CU.w) do
        if rec.x and (all or only[slot]) then spread = max(spread, sqrt((rec.x - sx) ^ 2 + (rec.z - sz) ^ 2)) end
    end
    local fx, fz = 0, 1
    if G.gcam then
        local a, _, b = U.vx(G.gcam.fwd)
        if a then
            local l = sqrt(a * a + b * b)
            if l > 0.1 then fx, fz = a / l, b / l end
        end
    end
    local d = 170 + spread * 1.25
    local px, py, pz = sx - fx * d, sy + 120 + spread * 0.55, sz - fz * d
    -- Land between the worms and the eye (a hill behind them): raise the eye, in two steps, while a ray from the
    -- middle of the group gets through.
    if wum.game.landRay then
        for _, lift in ipairs(DIR.WIDE_LIFTS) do
            if DIR.ray(sx, sy + 12, sz, px, py + lift, pz) ~= false then py = py + lift; break end
        end
    end
    return { px = px, py = py, pz = pz, tx = sx, ty = sy + 6, tz = sz, fov = 50 }
end
DIR.WIDE_LIFTS = { 0, 70, 150 }

function DIR.gamePose()
    local c = G.gcam
    if not c then return nil end
    local px, py, pz = U.vx(c.pos)
    local fx, fy, fz = U.vx(c.fwd)
    if not (px and fx) then return nil end
    return { px = px, py = py, pz = pz, tx = px + fx * 200, ty = py + fy * 200, tz = pz + fz * 200,
             fov = tonumber(c.fov) or 45 }
end

function DIR.lerpPose(a, b, e, lift)
    local p = { px = U.lerp(a.px, b.px, e), py = U.lerp(a.py, b.py, e), pz = U.lerp(a.pz, b.pz, e),
                tx = U.lerp(a.tx, b.tx, e), ty = U.lerp(a.ty, b.ty, e), tz = U.lerp(a.tz, b.tz, e),
                fov = U.lerp(a.fov or 45, b.fov or 45, e) }
    if lift and lift > 0 then
        local dx, dz = b.px - a.px, b.pz - a.pz
        local up = min(sqrt(dx * dx + dz * dz) * 0.3, 220) * sin(pi * e) * lift
        p.py, p.ty = p.py + up, p.ty + up * 0.4
    end
    return p
end

-- True when the straight path between two poses' eyes (through the lifted midpoint the dolly takes) misses the land.
function DIR.pathClear(a, b, lift)
    if not (a and b and wum.game.landRay) then return true end
    local m = DIR.lerpPose(a, b, 0.5, lift)
    local ok1, t1 = pcall(wum.game.landRay, a.px, a.py, a.pz, m.px, m.py, m.pz)
    local ok2, t2 = pcall(wum.game.landRay, m.px, m.py, m.pz, b.px, b.py, b.pz)
    return not (ok1 and type(t1) == "number") and not (ok2 and type(t2) == "number")
end

-- A sand wipe hides a cut: in over 0.3 s, the cut, out by 0.65 s. Returns the blend factor (0 before, 1 after).
function DIR.wipeAt(u)
    DIR.wipe = u < 0.3 and U.smooth(u / 0.3) or U.smooth((0.65 - u) / 0.35)
    return u < 0.3 and 0 or 1
end

function DIR.time()
    -- Hold ticks since the start, smoothed between ticks with the wall clock.
    if DIR.mode == "tour" and DIR.useTick then
        if G.tick ~= DIR.lastTick then DIR.lastTick, DIR.frac = G.tick, 0
        else DIR.frac = min(0.98, DIR.frac + G.dt * 50) end
        local T = max(0, G.tick - DIR.base + DIR.frac)
        if T < DIR.T then T = DIR.T end      -- never run backwards
        return T
    end
    return (G.now - DIR.t0) * 50
end

-- One worm's beats at u seconds into its stop.
function DIR.beats(rec, u, cam)
    local ev = rec.ev
    if u >= 0.25 and not ev.swirl then ev.swirl = true; PT.converge(rec) end
    if u >= 0.55 and not ev.grind then
        ev.grind = true
        AU.play("sand_grind", 1, U.rand(0.95, 1.05), rec.x and { x = rec.x, y = rec.y, z = rec.z } or nil)
    end
    rec.level = max(rec.level, U.smooth((u - 0.6) / 2.0))
    if u >= 1.75 then rec.mound = max(rec.mound, U.outBack((u - 1.75) / 0.85)) end
    if u >= 1.75 and not ev.dust then ev.dust = true; AU.play("dust_burst", 1, U.rand(0.92, 1.08)) end
    if u >= 2.55 and not ev.crunch then
        ev.crunch = true
        rec.level, rec.mound = 1, max(rec.mound, 1)
        PT.burst(rec, 1)
        AU.play("crunch", 1, U.rand(0.97, 1.03))
        DIR.shake = max(DIR.shake, cam and 1 or 0.4)
        HG.jolt = max(HG.jolt, 0.5)
    end
    if u >= 0.9 and u < 3.5 then
        local a = U.sat((u - 0.9) / 0.35) * U.sat((3.45 - u) / 0.3)
        BAN.caption(rec, a)
    end
end

function DIR.stopPose(s)
    return { px = s.tx + sin(s.a) * s.d * (s.d0 or 1), py = s.ty + s.h, pz = s.tz + cos(s.a) * s.d * (s.d0 or 1),
             tx = s.tx, ty = s.ty, tz = s.tz, fov = 44 }
end

-- Mid-shot: every 0.2 s the eye the camera is actually at is checked again (the dolly and the swing move it off the
-- chosen point). Two failed checks in a row switch to the stop's next fallback that still sees the worm, blending
-- from where the camera is over 0.7 s (a sand wipe when land lies between). At most two switches per stop.
function DIR.recheck(T, u)
    local s, rec = DIR.cur, DIR.curRec
    if not (s and rec and rec.x and DIR.pose) or u < 0.15 or u > 3.1 or G.now < (DIR.chkAt or 0) then return end
    DIR.chkAt = G.now + 0.2
    local p = DIR.pose
    local ok, vis, fb = DIR.stillSees(p.px, p.py, p.pz, rec)
    DIR.bad = ok and 0 or (DIR.bad or 0) + 1
    if DIR.bad < 2 or (DIR.switches or 0) >= 2 then return end
    for i, alt in ipairs(s.alts or {}) do
        local e = DIR.stopPose(alt)
        if DIR.stillSees(e.px, e.py, e.pz, rec) then
            table.remove(s.alts, i)
            alt.alts = s.alts
            DIR.from, DIR.cur = DIR.pose, alt
            DIR.blendAt, DIR.blendDur, DIR.blendLift = T, 0.7, 0.3
            DIR.segCut = not DIR.pathClear(DIR.pose, e, 0.3)
            DIR.switches, DIR.bad = (DIR.switches or 0) + 1, 0
            U.log(string.format("sandtide: %s hidden mid-shot (sight %.2f, near field %.2f): switching to off %d h %d d %d%s",
                tostring(rec.name), vis, fb, alt.off, alt.h, alt.d, DIR.segCut and " through a wipe" or ""))
            return
        end
    end
end

-- The wash shot: a short look at a cursed worm the rising water has just reached (between turns, render-only),
-- 2.8 s, ended at once by a turn start or a menu.
function DIR.washStart(rec)
    if DIR.active or DIR.rel or DIR.wash or BRK.showing() or not CFG.tour or not wum.render.cameraOverride or HG.overlay then return false end
    if not rec.x then return false end
    local from = DIR.gamePose()
    if not from then return false end
    local s = DIR.shot(rec)
    if not s then return false end
    local w = { rec = rec, at = G.now, ts = HG.ts, s = s, from = from, dur = 2.8 }
    w.cut = not DIR.pathClear(from, DIR.stopPose(s), 0.5)
    DIR.wash = w
    U.log("sandtide: wash shot for " .. tostring(rec.name))
    return true
end

function DIR.washUpdate()
    local w = DIR.wash
    local u = G.now - w.at
    DIR.wipe = 0
    if u >= w.dur or HG.ts ~= w.ts or HG.overlay then
        if DIR.cam then pcall(wum.render.cameraOverride, nil) end
        DIR.cam, DIR.wash = false, nil
        return
    end
    local s = w.s
    local a = s.a + 0.22 * U.smooth(u / w.dur) * ((s.side ~= 0) and s.side or 1)
    local d = s.d * 0.8
    local tgt = { px = s.tx + sin(a) * d, py = s.ty + s.h * 0.75, pz = s.tz + cos(a) * d, tx = s.tx, ty = s.ty - 5,
                  tz = s.tz, fov = 42 }
    local pose
    if u < 0.7 then
        pose = w.cut and DIR.lerpPose(w.from, tgt, DIR.wipeAt(u / 0.7 * 0.65), 0) or DIR.lerpPose(w.from, tgt, U.smoother(u / 0.7), 0.5)
    elseif u > w.dur - 0.5 then
        local g = DIR.gamePose() or w.from
        local e = (u - (w.dur - 0.5)) / 0.5
        pose = w.cut and DIR.lerpPose(tgt, g, DIR.wipeAt(e * 0.65), 0) or DIR.lerpPose(tgt, g, U.smoother(e), 0.5)
    else
        pose = tgt
    end
    DIR.applyPose(pose)
end

function DIR.update()
    if DIR.rel then DIR.release() end
    if DIR.wash then DIR.washUpdate() end
    if DIR.planCo then
        local ok, err = coroutine.resume(DIR.planCo)
        if not ok then U.warn("sandtide: stop planner: " .. tostring(err)); DIR.planCo = nil
        elseif coroutine.status(DIR.planCo) == "dead" then DIR.planCo = nil end
    end
    if not DIR.active then
        -- The curse came but no hold followed (the hold refused late): play the effects without the camera.
        if DIR.c and DIR.waitAt and G.now - DIR.waitAt > 3 then
            DIR.waitAt = nil
            DIR.start(DIR.c, nil, "quick")
        end
        return
    end
    local c = DIR.c
    local T = DIR.time()
    DIR.T = T
    local n = DIR.n
    local useCam = not DIR.camOff
    local quick = DIR.mode ~= "tour"
    local intro = quick and 60 or c.intro
    local per = quick and 40 or c.per
    local tourEnd = intro + n * per
    if quick then tourEnd = intro + (n - 1) * per + 150 end

    -- The worms' beats.
    for k, slot in ipairs(c.slots) do
        local rec = CU.w[slot]
        if rec and not rec.final then
            local u = (T - (intro + (k - 1) * per)) / 50
            if u >= 0 then
                if rec.alive or u > 3.5 then DIR.beats(rec, u, useCam) else rec.final = true end
            end
        end
    end

    -- The letterbox and the sounds that end with the tour.
    local endT = DIR.total
    local want = (T < endT - (quick and 0 or c.outro * 0.6)) and 1 or 0
    if quick or not useCam then want = 0 end
    DIR.letter = DIR.letter + (want - DIR.letter) * min(1, G.dt * 4)
    DIR.shake = DIR.shake * exp(-G.dt * 3.2)

    if T >= endT then DIR.finish(); return end

    if not useCam then return end
    -- The camera.
    local pose
    if T < intro then
        local wide = DIR.wide() or DIR.gamePose()
        local start = DIR.from or DIR.gamePose()
        DIR.from = start
        if not (wide and start) then DIR.abort("no camera"); return end
        local push = T / intro
        wide.py = wide.py - 18 * push
        pose = DIR.lerpPose(start, wide, U.smoother(T / (intro * 0.75)), 0.35)
    elseif T < tourEnd then
        local k = floor((T - intro) / per)
        if k ~= DIR.seg then
            DIR.seg = k
            DIR.from = DIR.pose
            local slot = c.slots[k + 1]
            local rec = CU.w[slot]
            DIR.cur = nil
            if rec and rec.alive then
                DIR.cur = DIR.planned[slot] or nil
                if not DIR.cur then DIR.cur = DIR.shot(rec) end
            end
            DIR.curRec = rec
            DIR.blendAt, DIR.blendDur, DIR.blendLift = intro + k * per, 0.95, 1
            DIR.switches, DIR.bad, DIR.chkAt = 0, 0, 0
            DIR.segCut = false
            if DIR.cur and DIR.from then
                local s0 = DIR.cur
                local a = s0.a
                local to = { px = s0.tx + sin(a) * s0.d * s0.d0, py = s0.ty + s0.h, pz = s0.tz + cos(a) * s0.d * s0.d0,
                             tx = s0.tx, ty = s0.ty, tz = s0.tz }
                DIR.segCut = not DIR.pathClear(DIR.from, to, 1)
            end
        end
        local u = (T - intro - k * per) / 50
        DIR.recheck(T, u)
        local s = DIR.cur
        local target
        if s then
            local tt = U.sat(u / 3.5)
            local a = s.a + s.side * (12 * pi / 180) * U.smooth(tt)
            local d = s.d * (s.d0 - (s.d0 - 0.94) * U.smooth(tt))
            -- a stop on a closer ring (land in the way further out) widens the lens and looks a little higher, so the
            -- whole figure, hat included, stays inside the letterbox instead of the hat filling the frame
            local near = s.d < 80
            target = { px = s.tx + sin(a) * d, py = s.ty + s.h * (1 - 0.1 * tt), pz = s.tz + cos(a) * d,
                       tx = s.tx, ty = s.ty - (near and 0 or 2), tz = s.tz, fov = near and (s.d < 50 and 62 or 54) or 44 }
        else
            target = DIR.wide() or DIR.gamePose()
        end
        local from = DIR.from or target
        local ub = (T - (DIR.blendAt or (intro + k * per))) / 50
        if DIR.segCut then
            pose = DIR.lerpPose(from, target, DIR.wipeAt(ub), 0)
        else
            pose = DIR.lerpPose(from, target, U.smoother(ub / (DIR.blendDur or 0.95)), DIR.blendLift or 1)
        end
    else
        local g = DIR.gamePose()
        if not g then DIR.abort("no game camera"); return end
        if not DIR.outFrom then
            DIR.outFrom = DIR.pose or g
            DIR.outCut = not DIR.pathClear(DIR.outFrom, g, 0.2)
        end
        local span = max(1, endT - tourEnd)
        if DIR.outCut then
            pose = DIR.lerpPose(DIR.outFrom, g, DIR.wipeAt((T - tourEnd) / 50), 0)
        else
            pose = DIR.lerpPose(DIR.outFrom, g, U.smoother((T - tourEnd) / (span * 0.9)), 0.2)
        end
        -- The outro closes on a sand wipe (DIR.finish holds it until the next turn's camera is in place).
        if T > endT - 16 then DIR.wipe = max(DIR.wipe or 0, U.smooth((T - (endT - 16)) / 14)) end
    end
    if not pose then return end
    DIR.pose = pose
    DIR.applyPose(pose)
end

-- Sends a pose to the render-only camera, with the decaying shake. `still` leaves the shake out.
function DIR.applyPose(pose, still)
    -- Shake: three incommensurate sines per axis, decaying, scaled by the effects setting.
    local sk = still and 0 or DIR.shake * CFG.fxk.shake * 2.6
    local ox, oy, oz = 0, 0, 0
    if sk > 0.01 then
        local t = G.now
        ox = (sin(t * 37.1) + 0.6 * sin(t * 53.7 + 1.3)) * sk
        oy = (sin(t * 41.3 + 0.7) + 0.6 * sin(t * 67.9)) * sk
        oz = (sin(t * 29.9 + 2.1) + 0.6 * sin(t * 59.3 + 0.4)) * sk
    end
    local sp = DIR.spec
    sp.pos.x, sp.pos.y, sp.pos.z = pose.px + ox, pose.py + oy, pose.pz + oz
    sp.target.x, sp.target.y, sp.target.z = pose.tx + ox * 0.4, pose.ty + oy * 0.4, pose.tz + oz * 0.4
    local dx, dy, dz = sp.pos.x - sp.target.x, sp.pos.y - sp.target.y, sp.pos.z - sp.target.z
    if dx * dx + dy * dy + dz * dz < 1 then sp.target.y = sp.target.y - 1 end
    sp.fov = U.clamp(pose.fov or 45, 10, 120)
    local ok, res, why = pcall(wum.render.cameraOverride, sp)
    if not ok or res ~= true then
        DIR.cam = false
        if ok and why == "busy" and DIR.active and DIR.mode == "tour" then
            -- another mod's cut-scene holds the camera (Kindjal's Grave Spade execution at the same turn end): the tour
            -- plays on without it and takes the camera the moment it is free
            if not DIR.busyAt then
                DIR.busyAt = G.now
                U.log("sandtide: the camera is busy (another mod's cut-scene): the tour waits for it")
            end
            return false
        end
        DIR.camOff = true
        DIR.rel, DIR.wash = nil, nil
        U.warn("sandtide: camera override refused: " .. tostring(ok and why or res))
        return false
    end
    if DIR.busyAt then
        U.log(string.format("sandtide: the camera came free after %.1f s: the tour has it", G.now - DIR.busyAt))
        DIR.busyAt = nil
    end
    DIR.cam = true
    -- the engine's HUD (name tags, team bars, the turn timer) stays out of the tour's picture, as in the break-out
    if wum.render.hideHud and (DIR.rel or (DIR.active and DIR.mode == "tour" and (DIR.T or 0) >= 17)) then
        pcall(wum.render.hideHud, 4)
    end
    return true
end

-------------------------------------------------------------------------------------------------------------- banners
-- The sand wipe over the whole screen at strength w (0..1): a haze of sand (never fully opaque: the scene stays dimly
-- visible behind it) and large dust puffs drifting across it, so a camera cut underneath is hidden by moving dust, not by
-- a flat card.
function BAN.wipe(w)
    w = U.sat(w)
    if w <= 0.01 then return end
    local W, H = G.sw, G.sh
    pcall(wum.draw.hudRect, 0, 0, W, H, U.col(0xC9A468, 0.8 * w), true)
    local puff = TX.get("dust_puff")
    if not (puff and wum.draw.hudImage) then
        pcall(wum.draw.hudRect, 0, 0, W, H, U.col(0xC9A468, 0.2 * w), true)
        return
    end
    local t = G.now
    for i = 0, 8 do
        local r = H * (0.42 + 0.22 * U.hash(i * 7.3))
        local sp = (0.10 + 0.14 * U.hash(i * 3.1 + 1)) * (i % 2 == 0 and 1 or -1)
        local cx = ((U.hash(i * 5.7 + 2) + t * sp) % 1.3 - 0.15) * W
        local cy = H * (0.12 + 0.76 * U.hash(i * 9.1 + 3)) + sin(t * 0.9 + i) * H * 0.03
        pcall(wum.draw.hudImage, cx - r, cy - r, cx + r, cy + r, puff,
            U.col(i % 3 == 0 and 0xF0DCAE or (i % 3 == 1 and 0xD9B67A or 0xB8935C), (0.5 + 0.2 * U.hash(i * 2.3)) * w))
    end
end

BAN.big, BAN.cap = nil, nil
function BAN.show(title, sub, rgb, dur, delay)
    BAN.big = { title = title, sub = sub, rgb = rgb, at = G.now + (delay or 0), dur = dur or 3 }
end
function BAN.caption(rec, a)
    BAN.cap = { rec = rec, a = a, at = G.now }
end
function BAN.draw()
    local s = G.sh / 1080
    local W, H = G.sw, G.sh
    -- The letterbox.
    if DIR.letter > 0.01 then
        local bh = floor(H * 0.09 * U.smooth(DIR.letter))
        pcall(wum.draw.hudRect, 0, 0, W, bh, U.col(0x000000, 0.92), true)
        pcall(wum.draw.hudRect, 0, H - bh, W, H, U.col(0x000000, 0.92), true)
    end
    local b = BAN.big
    if b then
        local t = G.now - b.at
        if t > b.dur + 0.8 then BAN.big = nil
        else
            local a = t < 0 and 0 or U.sat(t / 0.5) * U.sat((b.dur + 0.8 - t) / 0.8)
            -- A third of the way down: below the game's own turn-intro name and above the hourglass.
            local lb = max(DIR.letter or 0, BRK.letter or 0)
            local y = H * (0.33 - 0.125 * U.smooth(lb)) - (1 - U.outCubic(t / 0.8)) * 14 * s
            if TX.font() then
                -- the display face: the title lands with a small overshoot, a rule under it, the line below in bone
                local size = 62 * s * (1 + 0.22 * (1 - U.outCubic(t / 0.22)))
                local tw = TX.textW(b.title, 62 * s)
                HG.text(W / 2, y, b.title, size, b.rgb, a)
                local rw = tw * 0.5 * U.outCubic((t - 0.1) / 0.45)
                if rw > 1 then
                    pcall(wum.draw.hudRect, W / 2 - rw, y + 33 * s, W / 2 + rw, y + 37 * s, U.col(0x000000, 0.75 * a), true)
                    pcall(wum.draw.hudRect, W / 2 - rw + s, y + 34 * s, W / 2 + rw - s, y + 36 * s, U.col(b.rgb, a), true)
                end
                if b.sub then HG.text(W / 2, y + 58 * s, b.sub, 30 * s, COLS.bone, a * U.sat((t - 0.15) / 0.3)) end
            else
                local size = 46 * s
                local tw = #b.title * size * 0.52
                pcall(wum.draw.hudRect, W / 2 - tw * 0.62, y - 30 * s, W / 2 + tw * 0.62, y + 48 * s, U.col(0x120904, 0.72 * a), true)
                pcall(wum.draw.hudLine, W / 2 - tw * 0.55, y + 30 * s, W / 2 + tw * 0.55, y + 30 * s, U.col(b.rgb, 0.7 * a), 2 * s)
                HG.text(W / 2, y, b.title, size, b.rgb, a, COLS.ember)
                if b.sub then HG.text(W / 2, y + 42 * s, b.sub, 20 * s, COLS.bone, a * 0.9) end
            end
        end
    end
    BAN.wipe(DIR.wipe or 0)
    if DIR.active then DIR.wipe = 0 end   -- set again by the director while a wipe runs
    local c = BAN.cap
    if c then
        if G.now - c.at > 0.1 then BAN.cap = nil
        else
            local rec, a = c.rec, c.a
            local y = H * 0.72
            local name = tostring(rec.name or "")
            local rgb = COLS.team[rec.team or 0] or COLS.bone
            if TX.font() then
                -- the worm's name in its team's colour, large, "TURNED TO SAND" under it (no box: the face is outlined)
                HG.text(W / 2, y, name, 54 * s, rgb, a)
                HG.text(W / 2, y + 46 * s, "TURNED TO SAND", 28 * s, COLS.sand, a)
            else
                local size = 38 * s
                local tw = max(#name * size * 0.52, 300 * s)
                pcall(wum.draw.hudRect, W / 2 - tw * 0.7, y - 30 * s, W / 2 + tw * 0.7, y + 44 * s, U.col(0x0E0703, 0.5 * a), true)
                pcall(wum.draw.hudRect, W / 2 - tw * 0.7, y - 30 * s, W / 2 - tw * 0.7 + 5 * s, y + 44 * s, U.col(rgb, 0.9 * a), true)
                HG.text(W / 2, y, name, size, rgb, a)
                HG.text(W / 2, y + 30 * s, "TURNED TO SAND", 18 * s, COLS.sand, a * 0.9)
            end
        end
    end
end

-------------------------------------------------------------------------------------------------------------- 7.
-- Breaking out (the client side of the sim's Sandtide.Break lines). The sim decides everything: the window, the
-- technique, the turn end, the tear tick (anchor off, slowed, health cut) and the end of the hold. This plays it:
--   * the director: a timeline locked to the "s" line's tick t0 (the tour's DIR.useTick pattern), the letterbox, the
--     engine HUD hidden from 0.35 s, the banner, four shots (establish, strain, the tear's punch-in, the reveal), each
--     chosen from 8 sectors round the worm by land rays (DIR.sight, DIR.clearance, DIR.frameBlock, DIR.wormBlock) and
--     checked again while it runs, and the sand wipe out, which holds until the game camera is on the next turn;
--   * the staging, per technique, with wum.render.wormPose (body, clips, sliders, hand targets on the stone tail or on
--     ground rays). Without the body or palette layer (wormPoseCaps) the worm stays upright and only the camera, the
--     stone and the dust play;
--   * the tail: wum.render.wormStump from the tear on, set again every frame for the rest of the match, and the torn
--     tail as a procedural stone mesh (a tapered 8-sided tube through the tail bones, the petrify sand texture, a raw cap
--     at the break). Rend throws it (ballistic, it shatters to sand where it lands); Heave leaves it standing in the
--     mound for the rest of the match.
-- A client that gets the "s" line late (a reload, a late join) shows the final state: the stump and the stone, no show.
-- Timeline (ticks from t0, 50 a second), shared: 0 letterbox and banner; 17 hideHud; fin-28 the sand wipe; fin (the
-- sim's "e") the camera goes back under the wipe once the next turn's camera is in place.
-- Rend (tear 330, end 560): the worm turns to its tail (the tail is the stone mesh from then on: the body turns, the
--   stone stays where it lay), bends, both hands on the tail; heaves at 120, 200, 280; the snap at the tear, a fall
--   back, the tail swung overhead and thrown at tear+80.
-- Heave (tear 300, end 540): leans away from the tail, hands planted on the ground ahead; heaves at 140 and 230; at the
--   tear the body springs out of the mound and the stone tail stands up behind it.
-- Gnaw (tear 360, end 590): turns to its tail like Rend, curls down (body pitch and a nod at the neck) and the head is
--   carried so the mouth is on the stone tail; chews, twists, the tail parts at the tear and it spits the mouthful.
-- Shard (tear 380, end 610): a glass shard of the hourglass streaks into its hand, it turns side-on to its tail and saws
--   at the cut with the shard; the tail drops at the tear and the shard is flung away.
-- Beat points for the FX (st-12): b.mouth (Gnaw) and b.junction (every technique) are world points, set every frame.
BRK.K = {
    WIN = 60,             -- an "s" line more than this many ticks old is late: no show, the final state
    HIDE = 17,            -- the engine's HUD hidden from this tick (0.35 s)
    WIPE = 28,            -- the sand wipe starts this many ticks before the end
    RECHECK = 0.25,       -- seconds between the running shot's sight checks
    SECTORS = 8,
    -- the worm, measured on build #1077 (feet = the drawn mesh origin, 3 above the position): shoulders, hands
    CHEST = 12, HAND_UP = 9.5, HAND_F = 3.2, HAND_S = 3.4,
    -- the stone tail's radius along it (junction .. tip) and its colours
    RAD = { 4.7, 4.2, 3.4, 2.3, 1.0 }, RINGS = 10, SIDES = 12,
    STONE = { 0.80, 0.62, 0.40 }, FLESH = { 0.78, 0.36, 0.33 }, FLESH_DRY = { 0.93, 0.74, 0.58 },
    GRAV = 130,           -- the thrown tail's gravity (world units / s^2)
    -- the mouth (the lip bones' centre) and the head group's pivot (the neck) of an upright worm, in its frame (right,
    -- up, forward) from the feet; read from the bones at the capture when they can be
    MOUTH = { 0, 9.5, 5.0 }, NECK = { 0, 3.6, 0.3 },
    -- the worm's own skin under the stone crust (the torn tail must read as a piece of worm)
    SKIN = { 0.93, 0.62, 0.46 },
    GLASS = { 0.72, 0.90, 1.0 },
}
-- Per technique: tear and fin come from the "s" line; these are the beats (ticks from t0).
BRK.TECH = {
    rend  = { name = "REND", sub = "the two-handed yank", heaves = { 120, 200, 280 }, swap = 20, throw = 410 },
    heave = { name = "HEAVE", sub = "brace and heave", heaves = { 140, 230 } },
    -- Gnaw: turn (swap 20..60), curl down and bite (55..85), chew 100..300 (3 Hz, the big bites are the heaves), twist
    -- 300..tear (two crunches), the tail parts at the tear and the mouthful is spat at tear + spit.
    gnaw  = { name = "GNAW", sub = "bite and twist", heaves = { 150, 230, 290 }, swap = 20, chew = { 100, 300 },
              twist = 300, crunch = { 315, 345 }, spit = 22 },
    -- Shard: the glass streaks from the hourglass into the hand (fly 28..62), the worm turns side-on to its tail, the saw
    -- strokes (saw 90 .. tear - 12, 2.2 Hz rising to 3.4), the final stroke into the tear, the shard flung at tear + fling.
    shard = { name = "SHARD", sub = "saw with the hourglass glass", heaves = { 150, 240, 320 }, swap = 20,
              fly = { 28, 62 }, saw = 90, fling = 42 },
}
BRK.cur, BRK.freed, BRK.stubs, BRK.flying, BRK.seen, BRK.toll = nil, {}, {}, {}, {}, {}
BRK.letter, BRK.wipe, BRK.flash, BRK.shake, BRK.rel = 0, 0, 0, 0, nil
BRK.caps, BRK.stumpWhy, BRK.bs = nil, {}, { at = -100, on = false }
BRK.spec = { pos = { x = 0, y = 0, z = 0 }, target = { x = 0, y = 0, z = 0 }, fov = 45, frames = 4 }

local function bv(a, b, k) return { a[1] + (b[1] - a[1]) * k, a[2] + (b[2] - a[2]) * k, a[3] + (b[3] - a[3]) * k } end
local function bnorm(x, y, z)
    local l = sqrt(x * x + y * y + z * z)
    if l < 1e-6 then return 0, 1, 0, 0 end
    return x / l, y / l, z / l, l
end
-- Rodrigues: v turned by ang about the unit axis k.
local function brot(v, kx, ky, kz, ang)
    local c, s = cos(ang), sin(ang)
    local d = (kx * v[1] + ky * v[2] + kz * v[3]) * (1 - c)
    return { v[1] * c + (ky * v[3] - kz * v[2]) * s + kx * d,
             v[2] * c + (kz * v[1] - kx * v[3]) * s + ky * d,
             v[3] * c + (kx * v[2] - ky * v[1]) * s + kz * d }
end

function BRK.log(fmt, ...) U.log(string.format("sandtide: brk " .. fmt, ...)) end

function BRK.reset()
    if BRK.cur and not BRK.cur.done then BRK.emit("tear", { phase = "abort", slot = BRK.cur.slot }) end
    for slot, fr in pairs(BRK.freed) do
        if fr.maimedOn then BRK.emit("maimed", { slot = slot, on = false, amount = 0 }) end
    end
    AU.stop("trickle")
    if BRK.cur or BRK.rel then
        if BRK.camSet then pcall(wum.render.cameraOverride, nil) end
        if BRK.cur and BRK.cur.slot then pcall(wum.render.wormPose, BRK.cur.slot, nil) end
    end
    for _, s in ipairs(BRK.stubs) do if s.mesh then pcall(wum.draw.freeMesh, s.mesh) end end
    for _, f in ipairs(BRK.flying) do if f.mesh then pcall(wum.draw.freeMesh, f.mesh) end end
    if BRK.cur and BRK.cur.tube and BRK.cur.tube.mesh and not BRK.cur.tube.kept then pcall(wum.draw.freeMesh, BRK.cur.tube.mesh) end
    if BRK.cur and BRK.cur.shard and BRK.cur.shard.mesh and not BRK.cur.shard.flung then pcall(wum.draw.freeMesh, BRK.cur.shard.mesh) end
    BRK.arm = nil
    BRK.cur, BRK.freed, BRK.stubs, BRK.flying, BRK.seen, BRK.toll = nil, {}, {}, {}, {}, {}
    BRK.letter, BRK.wipe, BRK.flash, BRK.shake, BRK.rel, BRK.camSet, BRK.co = 0, 0, 0, 0, nil, false, nil
    BRK.caps, BRK.stumpWhy, BRK.hidden = nil, {}, false
    BRK.pours = {}
    for i = 1, BRK.TR.N do BRK.TR.ring[i] = nil end
end

-- Bloodsand says whether its gore is on (mod.bloodsand.state, every 2 s); the cap at the break is raw flesh only then.
-- Gore is Bloodsand's when it answered within 8 s, its Blood is on and it is 1.7 or newer (its state carries tear = true: it
-- takes mod.sandtide.tear and .maimed), and the player's own "Blood" setting is not off. Anything else is sand and dust
-- only: Sandtide never draws red itself. BRK.force ("sand" or "blood", SANDTIDE_BRKFX) is a look-check override.
function BRK.hearBloodsand(p)
    if type(p) ~= "table" then return end
    BRK.bs.at, BRK.bs.on, BRK.bs.tear = G.now, p.on == true, p.tear == true
end
function BRK.gore()
    if BRK.force then return BRK.force == "blood" end
    return G.now - BRK.bs.at < 8 and BRK.bs.on and BRK.bs.tear == true and CFG.blood > 0
end
-- A tail tear is 0.8 of an execution's gore, times the player's Blood setting (Bloodsand then scales it by its own).
function BRK.amount() return 0.8 * CFG.blood end
function BRK.emit(name, t)
    if wum.events and wum.events.emit then pcall(wum.events.emit, name, t) end
end

-- ---------------------------------------------------------------- the FX that are Sandtide's own
-- With Bloodsand's gore on, the blood at the tear, the pumping stump and the red smear trail are Bloodsand's (it hears
-- mod.sandtide.tear and .maimed). Everything else is here: stone chips and a dust ring at the tear, and, whenever the gore
-- is not Bloodsand's, sand pouring from the stump, a sand-streak trail behind the freed worm (a ring of 64 low meshes,
-- fading over 90 s) and a still pool where it stands.
BRK.SAND = { 0xEED09A, 0xD8B987, 0xB89A70 }
BRK.STONE = { 0xC9A070, 0xB0875A, 0xDDB98A }     -- sandstone, the cast's own colours (not grey rock)
BRK.TR = { ring = {}, head = 0, N = 64, STEP = 3, FADE = 90, still = 1.5 }
BRK.pours = {}

-- Where the tail came off a worm: a little behind its feet, at the tail's root height.
function BRK.stumpPos(w)
    local x, y, z = U.vx(w.pos)
    if not x then return nil end
    local yaw = tonumber(w.yaw) or 0
    return x - sin(yaw) * 2.5, y + 3, z - cos(yaw) * 2.5
end

function BRK.tearFx(j, dir)
    local k = CFG.fxk.parts
    -- chips of the sandstone crust, thrown out and a little along the tail, and a fan of sand with them
    for _ = 1, floor(22 * k) do
        local a = math.random() * 6.28
        local sp = U.rand(25, 80)
        local q = PT.spawn(1, j[1] + cos(a) * 2, j[2] + U.rand(0, 3), j[3] + sin(a) * 2, cos(a) * sp + dir[1] * 22, U.rand(30, 90),
            sin(a) * sp + dir[3] * 22, U.rand(0.9, 1.6), U.rand(1.0, 1.9), BRK.STONE[math.random(1, #BRK.STONE)], 1, -2.6, 0.15)
        if q then q.cap = 2 end
    end
    for _ = 1, floor(70 * k) do
        local a = math.random() * 6.28
        local sp = U.rand(15, 105)
        PT.spawn(1, j[1] + cos(a) * 1.5, j[2] + U.rand(0, 2), j[3] + sin(a) * 1.5, cos(a) * sp + dir[1] * 30, U.rand(20, 120),
            sin(a) * sp + dir[3] * 30, U.rand(0.7, 1.5), U.rand(0.5, 1.0), BRK.SAND[math.random(1, #BRK.SAND)], 0.95, -2.4, 0.3)
    end
    -- a column of dust thrown up from the break
    for i = 1, max(3, floor(7 * k)) do
        PT.spawn(2, j[1] + U.rand(-2, 2), j[2] + i * 1.2, j[3] + U.rand(-2, 2), dir[1] * U.rand(2, 9), U.rand(10, 26),
            dir[3] * U.rand(2, 9), U.rand(1.2, 2.2), U.rand(6, 10), 0xE4C795, U.rand(0.3, 0.5), 0.01, 1.0, 1.5)
    end
    -- a dust ring rolling out low from the break
    local n = max(6, floor(16 * k))
    local a0 = math.random() * 6.28
    for i = 1, n do
        local a = a0 + i / n * 6.283
        PT.spawn(2, j[1] + cos(a) * 4, j[2] - 1.5, j[3] + sin(a) * 4, cos(a) * 24, U.rand(1, 5), sin(a) * 24, U.rand(1.6, 2.6),
            U.rand(9, 14), 0xD8B987, U.rand(0.4, 0.6), 0.02, 1.1, 1.6)
    end
end

-- Sand running from a stump (grains falling, a few thrown out).
function BRK.pourSand(x, y, z, n)
    for _ = 1, n do
        local a = math.random() * 6.28
        PT.spawn(1, x + cos(a) * 1.2, y + U.rand(-1, 1), z + sin(a) * 1.2, cos(a) * U.rand(2, 9), U.rand(2, 12), sin(a) * U.rand(2, 9),
            U.rand(0.8, 1.5), U.rand(0.7, 1.3), BRK.SAND[math.random(1, #BRK.SAND)], 0.95, -1.7, 0.25)
    end
end

-- One flat unit quad (x, z in -0.5 .. 0.5), shared by every trail piece and pool.
function BRK.quad()
    if BRK.quadMesh ~= nil then return BRK.quadMesh or nil end
    BRK.quadMesh = false
    if not wum.draw.newMesh then return nil end
    local v, idx = {}, { 1, 2, 3, 1, 3, 4 }
    local c = { { -0.5, -0.5, 0, 0 }, { 0.5, -0.5, 1, 0 }, { 0.5, 0.5, 1, 1 }, { -0.5, 0.5, 0, 1 } }
    for i, q in ipairs(c) do
        local o = (i - 1) * 12
        v[o + 1], v[o + 2], v[o + 3], v[o + 4], v[o + 5], v[o + 6], v[o + 7], v[o + 8] = q[1], 0, q[2], 0, 1, 0, q[3], q[4]
        v[o + 9], v[o + 10], v[o + 11], v[o + 12] = 1, 1, 1, 1
    end
    local ok, h = pcall(wum.draw.newMesh, v, idx, "pntc")
    if ok and h then BRK.quadMesh = h; return h end
    U.warn("sandtide: trail quad mesh: " .. tostring(h))
    return nil
end

-- The ground under (x, z) near height y: its height and a normal tilted half way (as CU.ground).
function BRK.groundAt(x, y, z)
    if wum.game.landRay then
        local ok, t, nx, ny, nz = pcall(wum.game.landRay, x, y + 8, z, x, y - 8, z)
        if ok and type(t) == "number" and ny and ny > 0.3 then
            local ux, uy, uz = nx * 0.55, ny * 0.55 + 0.45, nz * 0.55
            local l = sqrt(ux * ux + uy * uy + uz * uz)
            return y + 8 - 16 * t, { ux / l, uy / l, uz / l }
        end
    end
    return y, { 0, 1, 0 }
end

function BRK.piece(x, y, z, yaw, w, l, a, pool)
    local TR = BRK.TR
    TR.head = TR.head % TR.N + 1
    local gy, up = BRK.groundAt(x, y, z)
    TR.ring[TR.head] = { x = x, y = gy, z = z, yaw = yaw, w = w, l = l, a = a, at = G.now, up = up, m = {}, pool = pool }
end

-- Every frame: each freed worm's trail (a piece every STEP units while it walks on the ground; a pool once it has stood
-- still), the sand from its stump, and the "maimed" message Bloodsand's smear trail wants every 2 s.
function BRK.trailUpdate()
    local TR, dt = BRK.TR, G.dt
    local sandy = not BRK.gore()
    local cur = BRK.cur
    for slot, fr in pairs(BRK.freed) do
        local w = G.byslot[slot]
        local x, y, z
        if w then x, y, z = U.vx(w.pos) end
        local alive = w ~= nil and w.alive == true
        -- Bloodsand's forced smear trail, kept alive every 2 s (on = false once when the worm is gone or the blood is off)
        local amount = BRK.amount()
        local want = alive and amount > 0
        if G.now - (fr.maimedAt or -10) >= 2 or (fr.maimedOn and not want) then
            if want or fr.maimedOn then BRK.emit("maimed", { slot = slot, on = want, amount = amount }) end
            fr.maimedAt, fr.maimedOn = G.now, want
        end
        if alive and x and dt > 0 and not (cur and cur.slot == slot and not cur.done) then
            if fr.lx then
                local dx, dz = x - fr.lx, z - fr.lz
                local d = sqrt(dx * dx + dz * dz)
                local vy = (y - fr.ly) / dt
                if d > 25 then
                    fr.speed, fr.acc, fr.still = 0, 0, 0            -- a placement, not a walk
                else
                    fr.speed = (fr.speed or 0) + (d / dt - (fr.speed or 0)) * min(1, dt * 8)
                    if d > 0.05 then fr.dx, fr.dz = dx / d, dz / d end
                    if fr.speed > 4 and abs(vy) < 25 then
                        fr.still = 0
                        if fr.pool then
                            if fr.pool.r > 1 then BRK.piece(fr.pool.x, fr.pool.y - 0.35, fr.pool.z, 0, fr.pool.r * 2.8, fr.pool.r * 2.8, 0.75, true) end
                            fr.pool = nil
                        end
                        fr.acc = (fr.acc or 0) + d
                        while fr.acc >= TR.STEP do
                            fr.acc = fr.acc - TR.STEP
                            if sandy and fr.dx then
                                local bx, bz = x - fr.dx * 3, z - fr.dz * 3
                                BRK.piece(bx, y, bz, math.atan(fr.dx, fr.dz), U.rand(7.0, 8.0), U.rand(6.5, 7.5), U.rand(0.8, 0.95))
                            end
                        end
                    elseif fr.speed < 4 then
                        fr.still = (fr.still or 0) + dt
                        if sandy and fr.still > TR.still and not fr.pool then
                            fr.pool = { x = x, y = (BRK.groundAt(x, y, z)), z = z, r = 0, at = G.now }
                        end
                    end
                end
                if fr.pool then fr.pool.r = 7 * (1 - exp(-(G.now - fr.pool.at) / 3)) end
                -- grains trickling from the stump
                if sandy and w then
                    fr.tacc = (fr.tacc or 0) + dt * ((fr.speed or 0) > 4 and 9 or 3) * CFG.fxk.parts
                    if fr.tacc >= 1 then
                        local sx, sy, sz = BRK.stumpPos(w)
                        local n = floor(fr.tacc)
                        fr.tacc = fr.tacc - n
                        if sx then BRK.pourSand(sx, sy, sz, n) end
                    end
                end
            end
            fr.lx, fr.ly, fr.lz = x, y, z
        elseif x then
            fr.lx, fr.ly, fr.lz, fr.speed, fr.acc = x, y, z, 0, 0
        end
    end
    -- the pour at the tear (sand fallback), 4 s long
    for i = #BRK.pours, 1, -1 do
        local pr = BRK.pours[i]
        local w = G.byslot[pr.slot]
        if G.now > pr.untilT or not w then table.remove(BRK.pours, i)
        else
            local x, y, z = BRK.stumpPos(w)
            if x then
                local k = U.sat((pr.untilT - G.now) / 4)
                pr.acc = (pr.acc or 0) + dt * (14 + 46 * k) * CFG.fxk.parts
                local n = floor(pr.acc)
                pr.acc = pr.acc - n
                BRK.pourSand(x, y, z, n)
            end
        end
    end
end

function BRK.drawTrail()
    local TR = BRK.TR
    local any = false
    for i = 1, TR.N do if TR.ring[i] then any = true; break end end
    if not any then
        for _, fr in pairs(BRK.freed) do if fr.pool then any = true; break end end
        if not any then return end
    end
    local mesh, tex = BRK.quad(), TX.get("dust_puff")
    if not (mesh and tex) then return end
    -- the furrow piece: a dark groove between two pale ridges (shading in the texture's grey), so it reads on sand and
    -- stone alike; overlapping pieces (6.5 to 7.5 long, one every 3 units) join into one stripe
    local drag = TX.get("sand_drag") or tex
    local opts = { lit = true, ambient = 0.7, cull = false, depthWrite = false, blend = "alpha" }
    for i = 1, TR.N do
        local p = TR.ring[i]
        if p then
            local age = G.now - p.at
            if age >= TR.FADE then TR.ring[i] = nil
            else
                local a = U.sat(p.a * 1.1) * (1 - age / TR.FADE) ^ 1.3 * U.sat(age * 4)
                local m = CU.matrix(p.m, p.x, p.y + 0.3, p.z, p.up, p.yaw, p.w, 1, p.l)
                if p.pool then pcall(wum.draw.mesh, mesh, tex, m, { 0.70, 0.56, 0.38, a }, opts)
                else pcall(wum.draw.mesh, mesh, drag, m, { 0.86, 0.72, 0.50, a }, opts) end
            end
        end
    end
    for _, fr in pairs(BRK.freed) do
        local pl = fr.pool
        if pl and pl.r > 0.3 then
            pl.m = CU.matrix(pl.m or {}, pl.x, pl.y + 0.35, pl.z, { 0, 1, 0 }, 0, pl.r * 2.8, 1, pl.r * 2.8)
            pcall(wum.draw.mesh, mesh, tex, pl.m, { 0.70, 0.56, 0.38, 0.8 * U.sat(pl.r / 2) }, opts)
        end
    end
end

function BRK.trickleOwner()
    local b = BRK.cur
    return b ~= nil and b.torn == true and not b.done
end

-- Which pose layers work here (once a match), and whether poses are worth trying at all.
function BRK.layers()
    if BRK.caps then return BRK.caps end
    local c = {}
    if wum.render.wormPoseCaps then
        local ok, r = pcall(wum.render.wormPoseCaps)
        if ok and type(r) == "table" then c = r end
    end
    local st = "-"
    if wum.render.wormPoseStatus then
        local ok, s = pcall(wum.render.wormPoseStatus)
        if ok then st = tostring(s) end
    end
    c.posed = c.body == true and c.palette == true and wum.render.wormPose ~= nil and st ~= "unsupported" and st ~= "disabled"
    c.stumps = c.stump == true and wum.render.wormStump ~= nil
    c.status0 = st
    BRK.caps = c
    BRK.log("layers body=%s palette=%s clips=%s stump=%s status=%s -> %s", tostring(c.body), tostring(c.palette),
        tostring(c.clips), tostring(c.stump), st, c.posed and "posed" or "upright")
    return c
end

-- ---------------------------------------------------------------- messages
function BRK.msg(p)
    local f = U.split(tostring(p and p.value or ""), ",")
    local k = f[1]
    local id, slot = math.tointeger(tonumber(f[2])), math.tointeger(tonumber(f[3]))
    if not (id and slot) then return end
    if k == "a" then
        BRK.arm = { id = id, slot = slot, tEnd = tonumber(f[5]) or (G.tick + 200), frames = 0 }
    elseif k == "c" then
        if BRK.arm and BRK.arm.id == id then BRK.arm = nil end
    elseif k == "s" then
        local a = BRK.arm
        if a and a.id == id then
            BRK.log("fan id=%d slot=%d: the fan showed %s (aim %.3f rad, %d armed frames); the sim plays %s: %s", id, slot,
                tostring(a.band), a.aim or 0, a.frames or 0, tostring(f[4]), a.band == f[4] and "match" or "MISMATCH")
            BRK.arm = nil
        end
        BRK.begin(f, false)
    elseif k == "t" then
        local b = BRK.cur
        if b and b.id == id then
            b.simTear, b.hp1 = tonumber(f[4]), tonumber(f[5])
            BRK.log("t id=%d slot=%d sim tick=%s client tick=%.0f T=%.1f (tear at %d) hp1=%s", id, slot, tostring(f[4]), G.tick,
                b.T or -1, b.tear, tostring(f[5]))
            if not b.torn and not b.done then BRK.tearNow(b, "t line") elseif b.done and not b.torn then BRK.markFreed(slot, nil) end
        else
            BRK.markFreed(slot, nil)
        end
    elseif k == "e" then
        local b = BRK.cur
        if b and b.id == id then
            b.simEnd = tonumber(f[4])
            BRK.log("e id=%d sim tick=%s client tick=%.0f", id, tostring(f[4]), G.tick)
            BRK.finish(b, "e")
        end
    elseif k == "x" then
        local b = BRK.cur
        if b and b.id == id then
            BRK.log("x id=%d why=%s client tick=%.0f", id, tostring(f[4]), G.tick)
            BRK.abort(b, tostring(f[4]))
        end
    end
end

-- Sandtide.State: every freed slot (the stump, for a client that missed the tear) and the break-out playing, if any.
function BRK.state(p)
    local v = tostring(p and p.value or "")
    for _, part in ipairs(U.split(v, "|")) do
        local key, val = string.match(part, "^(%w+)=(.*)$")
        if key == "freed" and val ~= "" then
            for _, e in ipairs(U.split(val, ",")) do
                local s = math.tointeger(tonumber(string.match(e, "^(%d+)")))
                if s and not BRK.freed[s] then BRK.markFreed(s, nil); BRK.log("freed slot %d from Sandtide.State", s) end
            end
        elseif key == "brk" and val ~= "-" and val ~= "" then
            local f = U.split(val, ",")
            local id = math.tointeger(tonumber(f[2]))
            if id and not BRK.seen[id] then BRK.begin(f, true) end
        end
    end
end

function BRK.markFreed(slot, tech)
    local fr = BRK.freed[slot]
    if not fr then fr = { at = G.now, late = true }; BRK.freed[slot] = fr end
    fr.tech = fr.tech or tech
end

-- The worm's frame from a yaw: right, up, forward (forward = (sin yaw, 0, cos yaw)).
function BRK.frame(yaw)
    local fx, fz = sin(yaw), cos(yaw)
    return { -fz, 0, fx }, { 0, 1, 0 }, { fx, 0, fz }
end

-- A point of the posed body: (x right, y up, z forward) in the worm's frame, pitched by p (degrees, + tips forward)
-- about the feet, turned to heading h (radians), plus the body's move.
function BRK.bodyPt(b, x, y, z, p, h, mv)
    local pr = (p or 0) * pi / 180
    local cp, sp = cos(pr), sin(pr)
    local y2, z2 = y * cp - z * sp, y * sp + z * cp
    local r, _, f = BRK.frame(h)
    local o = b.feet
    mv = mv or { 0, 0, 0 }
    return { o[1] + r[1] * x + f[1] * z2 + mv[1], o[2] + y2 + mv[2], o[3] + r[3] * x + f[3] * z2 + mv[3] }
end

function BRK.begin(f, fromState)
    local id, slot = math.tointeger(tonumber(f[2])), math.tointeger(tonumber(f[3]))
    local tech = tostring(f[4] or "rend")
    local t0, tear, fin = tonumber(f[5]), tonumber(f[6]), tonumber(f[7])
    local x, y, z, yaw, hp0 = tonumber(f[8]), tonumber(f[9]), tonumber(f[10]), tonumber(f[11]), tonumber(f[12])
    if not (id and slot and t0 and tear and fin and x) then return end
    if BRK.seen[id] then return end
    BRK.seen[id] = true
    if BRK.cur then BRK.abort(BRK.cur, "superseded") end
    local age = G.tick - t0
    local live = age >= -5 and age < BRK.K.WIN
    local w = G.byslot[slot]
    -- the drawn yaw is the client's (worms()[i].yaw, the convention wormPose's heading uses); the sim's goes to the log
    local cyaw = w and tonumber(w.yaw)
    if cyaw then BRK.log("yaw sim %.3f client %.3f", yaw or 0, cyaw); yaw = cyaw end
    local b = { id = id, slot = slot, tech = BRK.TECH[tech] and tech or "rend", t0 = t0, tear = tear, fin = fin,
                pos = { x, y, z }, yaw = yaw or 0, hp0 = hp0, at = G.now, gtick = G.tick, live = live, T = 0,
                lastTick = G.tick, frac = 0, ev = {}, team = w and tonumber(w.team) or 0,
                name = w and w.name or ("Worm " .. slot), ts = G.m and G.m.turnsStarted }
    b.spec = BRK.TECH[b.tech]
    b.feet = { x, y + 3, z }
    local caps = BRK.layers()
    b.posed, b.stumps = caps.posed, caps.stumps
    b.cam = CFG.tour and wum.render.cameraOverride ~= nil
    BRK.log("start id=%d slot=%d tech=%s t0=%d tear=+%d end=+%d client tick=%.0f age=%d %s%s posed=%s stump=%s camera=%s",
        id, slot, b.tech, t0, tear, fin, G.tick, age, live and "live" or "late", fromState and " (State)" or "",
        tostring(b.posed), tostring(b.stumps), tostring(b.cam))
    if not live then
        -- the final state only
        if age >= tear then
            BRK.markFreed(slot, b.tech)
            if b.stumps then BRK.finalStone(b) end
        end
        return
    end
    BRK.cur = b
    BRK.rel = nil
    b.r, b.u, b.f = BRK.frame(b.yaw)
    b.capture = 0
    local sp = b.spec
    BAN.show("BREAKING OUT", sp.name .. ": " .. sp.sub, COLS.sand, 2.4, 0.15)
    BRK.emit("tear", { phase = "start", slot = slot, tech = b.tech, tearIn = max(0, tear - age) / 50, amount = BRK.amount() })
    AU.play("rumble", 0.8, 1.15)
    BRK.shake = 0.35
    -- the shots are planned over the next frames (a coroutine; the land rays are budgeted per frame)
    if b.cam then
        b.plan = {}
        BRK.co = coroutine.create(function() BRK.planAll(b) end)
    end
end

-- ---------------------------------------------------------------- the tail's geometry and the stone mesh
-- The tail as drawn (wormBones while the worm is tracked, before any edit): the junction (tailCut) and the tail,
-- tail2 and tail3 pivots, with the tip one tail3 segment on. Without bones, the measured lie of an upright worm's
-- tail (behind and along the ground) from its feet and yaw.
BRK.CANON = { { 0, -3.2, -1.6 }, { 0, -3.4, -4.5 }, { 0, -3.5, -8.0 }, { 0, -3.6, -11.5 }, { 0, -3.6, -15.0 } }
function BRK.canonTail(b)
    local pts = {}
    for i, c in ipairs(BRK.CANON) do pts[i] = BRK.bodyPt(b, c[1], c[2], c[3], 0, b.yaw) end
    return pts
end
function BRK.readTail(b, bones)
    local function v(k)
        local p = bones and bones[k]
        if type(p) ~= "table" then return nil end
        local x, y, z = U.vx(p)
        if x then return { x, y, z } end
    end
    local j, t1, t2, t3 = v("tailCut"), v("tail"), v("tail2"), v("tail3")
    if not (j and t1 and t2 and t3) then return nil end
    local tip = { t3[1] + (t3[1] - t2[1]) * 1.1, t3[2] + (t3[2] - t2[2]) * 1.1, t3[3] + (t3[3] - t2[3]) * 1.1 }
    local pts = { j, t1, t2, t3, tip }
    -- a degenerate chain (the bones on top of each other: a stumped or curled tail) falls back to the canonical lie
    local len = 0
    for i = 2, #pts do len = len + sqrt((pts[i][1] - pts[i - 1][1]) ^ 2 + (pts[i][2] - pts[i - 1][2]) ^ 2 + (pts[i][3] - pts[i - 1][3]) ^ 2) end
    if len < 5 then return nil end
    return pts
end

-- A tapered tube through pts (world), resampled to `rings` rings, 8 sides, built relative to pts[1]. radii: one per
-- input point. The cap at the start is the break (flesh, or dry flesh without Bloodsand's gore); the end closes to a
-- point. Vertex colours carry the stone's mottling. Returns {mesh, len, grip (local), axis (unit, local)} or nil.
function BRK.tube(pts, radii, rings, seed, capRGB)
    if not (wum.draw.newMesh and #pts >= 2) then return nil end
    local o = pts[1]
    local L = { 0 }
    for i = 2, #pts do
        L[i] = L[i - 1] + sqrt((pts[i][1] - pts[i - 1][1]) ^ 2 + (pts[i][2] - pts[i - 1][2]) ^ 2 + (pts[i][3] - pts[i - 1][3]) ^ 2)
    end
    local total = L[#pts]
    if total < 1 then return nil end
    local function at(s)
        local i = 2
        while i < #pts and L[i] < s do i = i + 1 end
        local k = U.sat((s - L[i - 1]) / max(1e-4, L[i] - L[i - 1]))
        local p = bv(pts[i - 1], pts[i], k)
        local r = (radii[i - 1] or 1) + ((radii[i] or 1) - (radii[i - 1] or 1)) * k
        local tx, ty, tz = bnorm(pts[i][1] - pts[i - 1][1], pts[i][2] - pts[i - 1][2], pts[i][3] - pts[i - 1][3])
        return p, r, { tx, ty, tz }
    end
    local SIDES = BRK.K.SIDES
    local v, idx = {}, {}
    local function put(x, y, z, nx, ny, nz, u, vv, c)
        local n = #v
        v[n + 1], v[n + 2], v[n + 3], v[n + 4], v[n + 5], v[n + 6] = x - o[1], y - o[2], z - o[3], nx, ny, nz
        v[n + 7], v[n + 8], v[n + 9], v[n + 10], v[n + 11], v[n + 12] = u, vv, c[1], c[2], c[3], 1
        return n / 12 + 1
    end
    local ring0 = nil
    local rings_ = {}
    -- the cross-section's first axis, carried from ring to ring (parallel transport: the tube never twists)
    local rx, ry, rz = 0, 1, 0
    do
        local _, _, t = at(0)
        if abs(t[2]) > 0.9 then rx, ry, rz = 1, 0, 0 end
    end
    for r = 0, rings do
        local s = total * r / rings
        local p, rad, t = at(s)
        local d = rx * t[1] + ry * t[2] + rz * t[3]
        local ax, ay, az = bnorm(rx - t[1] * d, ry - t[2] * d, rz - t[3] * d)
        rx, ry, rz = ax, ay, az
        local bx, by, bz = t[2] * az - t[3] * ay, t[3] * ax - t[1] * az, t[1] * ay - t[2] * ax
        local row = {}
        for sI = 0, SIDES do
            local a = sI / SIDES * 2 * pi
            -- a lumpy ring (its own swell, a little per side), never a twist from side to side
            local h = U.hash(seed + r * 13.1) * 0.12 + U.hash(seed + r * 5.3 + (sI % SIDES) * 3.7) * 0.06
            -- the tip closes round (a worm's tail, not a spike): the last two rings draw in
            local rr = rad * (0.91 + h) * (r == rings and 0.25 or (r == rings - 1 and 0.72 or 1))
            local nx, ny, nz = ax * cos(a) + bx * sin(a), ay * cos(a) + by * sin(a), az * cos(a) + bz * sin(a)
            local shade = 0.9 + 0.14 * U.hash(seed * 0.7 + r * 5.3 + sI * 1.9)
            -- the worm's skin under patches of the sandstone crust: bare skin at the torn end, more and more crust toward
            -- the tip, where the curse began (blotches a few facets wide, not per-vertex noise)
            local C, S = BRK.K.STONE, BRK.K.SKIN
            local blot = U.hash(seed * 1.3 + floor(r / 2) * 2.7 + floor((sI % SIDES) / 2) * 4.1)
            local q = U.sat(-0.25 + 1.15 * (r / rings) + 0.7 * (blot - 0.5))
            q = q * q * (3 - 2 * q)
            row[sI] = put(p[1] + nx * rr, p[2] + ny * rr, p[3] + nz * rr, nx, ny, nz, sI / SIDES * 1.5, s / 9,
                { (S[1] + (C[1] - S[1]) * q) * shade, (S[2] + (C[2] - S[2]) * q) * shade, (S[3] + (C[3] - S[3]) * q) * shade })
        end
        rings_[r] = { row = row, p = p, t = t, rad = rad }
        if r == 0 then ring0 = rings_[r] end
    end
    for r = 0, rings - 1 do
        local A, B = rings_[r].row, rings_[r + 1].row
        for sI = 0, SIDES - 1 do
            idx[#idx + 1], idx[#idx + 2], idx[#idx + 3] = A[sI], B[sI], A[sI + 1]
            idx[#idx + 1], idx[#idx + 2], idx[#idx + 3] = A[sI + 1], B[sI], B[sI + 1]
        end
    end
    -- the break: a disc of raw flesh with a pale ring of stone round it, facing back along the tube
    local t0 = ring0.t
    local cx, cy, cz = ring0.p[1] - t0[1] * 0.3, ring0.p[2] - t0[2] * 0.3, ring0.p[3] - t0[3] * 0.3
    local centre = put(cx, cy, cz, -t0[1], -t0[2], -t0[3], 0.5, 0.5, capRGB)
    local rim = {}
    for sI = 0, SIDES do
        local base = (ring0.row[sI] - 1) * 12
        local px, py, pz = v[base + 1] + o[1], v[base + 2] + o[2], v[base + 3] + o[3]
        local k = 0.78
        rim[sI] = put(cx + (px - cx) * k, cy + (py - cy) * k, cz + (pz - cz) * k, -t0[1], -t0[2], -t0[3], 0.5, 0.5,
            { capRGB[1] * 0.85, capRGB[2] * 0.8, capRGB[3] * 0.8 })
    end
    for sI = 0, SIDES - 1 do
        idx[#idx + 1], idx[#idx + 2], idx[#idx + 3] = centre, rim[sI + 1], rim[sI]
        idx[#idx + 1], idx[#idx + 2], idx[#idx + 3] = rim[sI], rim[sI + 1], ring0.row[sI]
        idx[#idx + 1], idx[#idx + 2], idx[#idx + 3] = rim[sI + 1], ring0.row[sI + 1], ring0.row[sI]
    end
    local ok, h = pcall(wum.draw.newMesh, v, idx, "pntc")
    if not ok or not h then U.warn("sandtide: stone tail mesh: " .. tostring(h)); return nil end
    local gp = at(total * 0.42)
    return { mesh = h, len = total, grip = { gp[1] - o[1], gp[2] - o[2], gp[3] - o[3] }, origin = { o[1], o[2], o[3] },
             tip = { pts[#pts][1] - o[1], pts[#pts][2] - o[2], pts[#pts][3] - o[3] } }
end

-- A column-major model matrix from three column vectors (the images of local x, y, z) and the place of local `piv`.
function BRK.model(m, cx, cy, cz, piv, at)
    m = m or {}
    m[1], m[2], m[3], m[4] = cx[1], cx[2], cx[3], 0
    m[5], m[6], m[7], m[8] = cy[1], cy[2], cy[3], 0
    m[9], m[10], m[11], m[12] = cz[1], cz[2], cz[3], 0
    -- world = at + R (v - piv)
    m[13] = at[1] - (cx[1] * piv[1] + cy[1] * piv[2] + cz[1] * piv[3])
    m[14] = at[2] - (cx[2] * piv[1] + cy[2] * piv[2] + cz[2] * piv[3])
    m[15] = at[3] - (cx[3] * piv[1] + cy[3] * piv[2] + cz[3] * piv[3])
    m[16] = 1
    return m
end
local BRK_I = { { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 } }
-- The three columns turned by ang about the unit axis k (world).
function BRK.turn(cols, kx, ky, kz, ang)
    return { brot(cols[1], kx, ky, kz, ang), brot(cols[2], kx, ky, kz, ang), brot(cols[3], kx, ky, kz, ang) }
end

function BRK.capColour() return BRK.gore() and BRK.K.FLESH or BRK.K.FLESH_DRY end

-- The stone that stays in the mound for the rest of the match: Heave's tail standing up out of it, Rend's broken base.
-- `pts` is the tail as it lay; for Heave the tube is stood up about its buried tip.
function BRK.standing(b, pts, k)
    local tip, j = pts[#pts], pts[1]
    local dx, dz = j[1] - tip[1], j[3] - tip[3]
    local ax, _, az = bnorm(dz, 0, -dx)    -- the horizontal axis across the tail
    local ang = -1.05 * k                   -- the junction end comes up over the tip
    return ax, az, ang
end

function BRK.finalStone(b)
    local pts = b.tail or BRK.canonTail(b)
    if b.tech == "heave" then
        local tb = BRK.tube(pts, BRK.K.RAD, BRK.K.RINGS, b.slot * 3.1 + b.id, BRK.capColour())
        if tb then
            local ax, az, ang = BRK.standing(b, pts, 1)
            local tipL = tb.tip
            local cols = BRK.turn(BRK_I, ax, 0, az, ang)
            local tipW = { tb.origin[1] + tipL[1], tb.origin[2] + tipL[2] - 1.2, tb.origin[3] + tipL[3] }
            BRK.stubs[#BRK.stubs + 1] = { mesh = tb.mesh, m = BRK.model(nil, cols[1], cols[2], cols[3], tipL, tipW), slot = b.slot }
        end
    else
        if b.tech == "gnaw" or b.tech == "shard" then
            -- the tail lies where it parted from the base (late clients: Gnaw and Shard never throw it)
            local tb = BRK.tube(pts, BRK.K.RAD, BRK.K.RINGS, b.slot * 3.1 + b.id, BRK.capColour())
            if tb then
                local j, tip = pts[1], pts[#pts]
                local ax, _, az = bnorm(tip[1] - j[1], 0, tip[3] - j[3])
                local g = tb.grip
                local gw = { tb.origin[1] + g[1], tb.origin[2] + g[2], tb.origin[3] + g[3] }
                local pl = BRK.parted({ axis = { ax, 0, az }, gripW = gw }, 1)
                BRK.stubs[#BRK.stubs + 1] = { mesh = tb.mesh, m = BRK.model(nil, pl.cols[1], pl.cols[2], pl.cols[3], g, pl.at), slot = b.slot }
            end
        end
        local j = pts[1]
        local d = { pts[2][1] - j[1], pts[2][2] - j[2], pts[2][3] - j[3] }
        local short = { { j[1], j[2] - 1.5, j[3] }, { j[1] + d[1] * 0.35, j[2] + 1.4, j[3] + d[3] * 0.35 } }
        local tb = BRK.tube(short, { 3.2, 2.6 }, 2, b.slot * 1.7 + b.id, BRK.K.FLESH_DRY)
        if tb then BRK.stubs[#BRK.stubs + 1] = { mesh = tb.mesh, m = BRK.model(nil, BRK_I[1], BRK_I[2], BRK_I[3], { 0, 0, 0 }, tb.origin), slot = b.slot } end
    end
end

-- ---------------------------------------------------------------- shots
-- A shot: an eye in one of 8 sectors round its focus, at a distance and one of two heights, scored by what it sees:
-- the worm's figure (DIR.sight with the full point set), the stone tail's junction and tip, the land in front of the
-- lens (DIR.frameBlock), the ground under the line of sight (DIR.clearance), other worms (DIR.wormBlock), the way
-- back from the focus to the eye (an eye inside a hill sees nothing), and the shot's own taste (`pref`, 0..1, by the
-- sector's direction). The sectors are ranked; the shot keeps the list for the mid-shot fallbacks. The worst case is a
-- top-down eye.
BRK.SHOTS = {
    establish = { d = 120, els = { 25, 38 }, fov = 46 },
    strain    = { d = 82, els = { 12, 24 }, fov = 40 },
    close     = { d = 68, els = { 10, 18 }, fov = 46 },   -- wide enough for the head (and most of a hat) over the work
    tear      = { d = 84, els = { 14, 26 }, fov = 40 },
    reveal    = { d = 150, els = { 22, 36 }, fov = 46 },
}
function BRK.sectorDir(k) local a = k / BRK.K.SECTORS * 2 * pi; return sin(a), cos(a), a end

function BRK.eyeOf(F, a, el, d)
    local ce = cos(el * pi / 180)
    return { F[1] + sin(a) * ce * d, F[2] + sin(el * pi / 180) * d, F[3] + cos(a) * ce * d }
end

function BRK.scoreEye(b, e, F, rec, extra)
    local vis = DIR.sight(e[1], e[2], e[3], rec, DIR.ptsFull)
    local back = DIR.ray(F[1], F[2], F[3], e[1], e[2], e[3])
    if back == false then vis = vis * 0.25 end
    local tv, tn = 0, 0
    for _, p in ipairs(extra or {}) do
        local r = DIR.ray(e[1], e[2], e[3], p[1], p[2], p[3])
        tn = tn + 1
        if r == true then tv = tv + 1 elseif r == nil then tv = tv + 0.5 end
    end
    local pen = DIR.wormBlock(e[1], e[2], e[3], rec) + DIR.clearance(e[1], e[2], e[3], rec) + DIR.frameBlock(e[1], e[2], e[3], rec)
    return vis, (tn > 0 and tv / tn or 1), pen
end

-- Plans one shot: every sector at both heights (the closer ring when nothing is good), sorted best first.
function BRK.planShot(b, name, F, pref, extra)
    local S = BRK.SHOTS[name]
    local rec = { slot = b.slot, x = b.feet[1], y = b.feet[2] - 3, z = b.feet[3], yaw = b.yaw, name = b.name }
    local list = {}
    local rays0 = DIR.rays
    for _, dk in ipairs({ 1, 0.65 }) do
        for k = 0, BRK.K.SECTORS - 1 do
            local sx, sz, a = BRK.sectorDir(k)
            for _, el in ipairs(S.els) do
                local e = BRK.eyeOf(F, a, el, S.d * dk)
                local vis, tvis, pen = BRK.scoreEye(b, e, F, rec, extra)
                local p = pref and pref(sx, sz) or 0.5
                -- the lower eye first (worm height: the face and the hands read, a hat does not fill the frame)
                local s = vis * 2 + tvis * 0.8 - pen * 1.6 + p * 0.9 - (dk < 1 and 0.25 or 0) - (el > S.els[1] and 0.15 or 0)
                list[#list + 1] = { k = k, a = a, el = el, d = S.d * dk, vis = vis, tvis = tvis, pen = pen, pref = p, s = s, e = e }
            end
        end
        table.sort(list, function(p, q) return p.s > q.s end)
        if list[1] and list[1].vis >= 0.7 and list[1].pen < 0.4 then break end
    end
    local best = list[1]
    if not best or best.vis < 0.4 then
        -- top-down: high over the focus, a little toward the game camera's side
        local e = { F[1] + 12, F[2] + 170, F[3] + 12 }
        table.insert(list, 1, { k = -1, a = 0, el = 85, d = 170, vis = 1, tvis = 1, pen = 0, pref = 0, s = -9, e = e, top = true })
        best = list[1]
    end
    BRK.log("shot %s: sector %d el %d d %.0f sight %.2f tail %.2f pen %.2f pref %.2f (%d candidates, %d rays)", name, best.k,
        best.el, best.d, best.vis, best.tvis, best.pen, best.pref, #list, DIR.rays - rays0)
    return { name = name, F = F, list = list, cur = best, fov = S.fov, bad = 0, chkAt = 0, switches = 0, rec = rec, extra = extra }
end

-- The shots of a break-out, in the order they are needed. Preferences:
--   establish: the side the game camera is on (no jump in direction), then the worm's front;
--   strain: a three-quarter view of the face (Rend: the worm faces its tail; Heave: away from it);
--   tear: side-on to the worm-tail axis; reveal: side-on to the throw (Rend) or the spring (Heave).
function BRK.planAll(b)
    local c0 = BRK.canonTail(b)
    local F0 = { b.feet[1], b.feet[2] + 8, b.feet[3] }
    local cm = { (c0[1][1] + c0[5][1]) * 0.5, c0[1][2] + 2, (c0[1][3] + c0[5][3]) * 0.5 }
    local gx0, gz0 = 0, 0
    if G.gcam then
        local px, _, pz = U.vx(G.gcam.pos)
        if px then gx0, _, gz0 = bnorm(px - b.feet[1], 0, pz - b.feet[3]) end
    end
    local turns = b.tech == "rend" or b.tech == "gnaw" or b.tech == "shard"
    local fz0 = turns and { -b.f[1], -b.f[3] } or { b.f[1], b.f[3] }
    b.plan.establish = BRK.planShot(b, "establish", F0, function(sx, sz)
        local c = sx * fz0[1] + sz * fz0[2]
        return 0.6 * U.sat(sx * gx0 + sz * gz0) + 0.4 * U.sat(1 - abs(c - 0.6) / 1.2)
    end, { { c0[1][1], c0[1][2] + 2, c0[1][3] }, cm })
    while not b.tail do coroutine.yield() end
    local pts = b.tail
    local j, tip = pts[1], pts[#pts]
    local dx, _, dz = bnorm(tip[1] - j[1], 0, tip[3] - j[3])
    b.axis = { dx, 0, dz }          -- from the junction toward the tail's tip
    local face = (b.tech == "rend" or b.tech == "gnaw") and { dx, dz } or { b.f[1], b.f[3] }
    if b.tech == "shard" then
        -- side-on to the tail: faces 72 degrees off it, the saw hand on the tail's side
        local a = math.atan(dx, dz) + BRK.shardSide(b) * 1.25
        face = { sin(a), cos(a) }
    end
    -- Rend and Gnaw face along their tail, so their three-quarter is nearer side-on (the hands and the mouth on the tail
    -- must show); Shard's is a front three-quarter on the saw hand's side
    -- Heave leans forward over its planted hands, its head (and hat) toward a front eye: its strain is seen from the side,
    -- a little to the front (the arched body, the face in profile, the tail behind)
    local want = (b.tech == "rend" or b.tech == "gnaw") and 0.3 or (b.tech == "heave" and 0.18 or 0.6)
    local function threeQ(sx, sz)
        local c = sx * face[1] + sz * face[2]            -- 1 = straight at the face
        return U.sat(1 - abs(c - want) / 1.2)
    end
    local function side(sx, sz) return 1 - abs(sx * dx + sz * dz) end
    local mid = { (j[1] + tip[1]) * 0.5, j[2] + 2, (j[3] + tip[3]) * 0.5 }
    local tailPts = { { j[1], j[2] + 2, j[3] }, mid }
    local Fj = { (b.feet[1] + mid[1]) * 0.5, b.feet[2] + 6, (b.feet[3] + mid[3]) * 0.5 }
    if b.tech == "heave" then Fj = { b.feet[1] + b.f[1] * 3, b.feet[2] + 7, b.feet[3] + b.f[3] * 3 } end
    b.plan.tear = BRK.planShot(b, "tear", Fj, side, tailPts)
    if b.tech == "gnaw" or b.tech == "shard" then
        -- Gnaw: near the front of the face pressed onto the tail; Shard: a front three-quarter from the saw hand's side.
        -- Both low and close, on the work: the bite a few units along the tail, the cut at the junction.
        local tw = { face[1], face[2] }
        if b.tech == "shard" then
            local sg = BRK.shardSide(b)
            local rx, rz = -face[2], face[1]                 -- BRK.frame's right at that facing
            tw = { face[1] * 0.64 + rx * sg * 0.77, face[2] * 0.64 + rz * sg * 0.77 }
        end
        local q = BRK.along(pts, b.tech == "gnaw" and 5 or 1)
        local Fw = { (b.feet[1] + q[1]) * 0.5, q[2] + 9, (b.feet[3] + q[3]) * 0.5 }
        b.plan.strain = BRK.planShot(b, "close", Fw, function(sx, sz)
            local c = sx * tw[1] + sz * tw[2]
            return U.sat(1 - abs(c - (b.tech == "gnaw" and 0.85 or 0.9)) / 1.2)
        end, tailPts)
        b.plan.strain.name = "strain"
    else
        b.plan.strain = BRK.planShot(b, "strain", Fj, threeQ, tailPts)
    end
    b.plan.reveal = BRK.planShot(b, "reveal", F0, function(sx, sz)
        -- side-on, and the same side as the tear shot (the pull-back is a glide, not a cut)
        local t = b.plan.tear and b.plan.tear.cur
        local same = t and (sx * sin(t.a) + sz * cos(t.a)) or 0
        return 0.6 * side(sx, sz) + 0.4 * U.sat(same)
    end, tailPts)
    b.planned = true
end

-- Is the running shot's eye still clear? Every RECHECK s; two failures in a row cut to the next sector of the shot's
-- list that sees the worm now (at most 3 switches a shot).
function BRK.recheck(b, shot, eye)
    if not (shot and eye) or G.now < shot.chkAt then return end
    shot.chkAt = G.now + BRK.K.RECHECK
    local ok, vis, fb = DIR.stillSees(eye[1], eye[2], eye[3], shot.rec)
    shot.bad = ok and 0 or shot.bad + 1
    if shot.bad < 2 or shot.switches >= 3 then return end
    for _, c in ipairs(shot.list) do
        if c ~= shot.cur and not c.top and c.vis >= 0.6 then
            local okc = DIR.stillSees(c.e[1], c.e[2], c.e[3], shot.rec)
            if okc then
                BRK.log("%s blocked mid-shot (sight %.2f, near field %.2f): sector %d el %d d %.0f", shot.name, vis or -1,
                    fb or -1, c.k, c.el, c.d)
                shot.cur, shot.bad, shot.switches = c, 0, shot.switches + 1
                b.cut = true
                return
            end
        end
    end
end

-- ---------------------------------------------------------------- the staging (wum.render.wormPose)
function BRK.ground(x, y, z)
    if not wum.game.landRay then return y end
    local ok, t = pcall(wum.game.landRay, x, y + 20, z, x, y - 25, z)
    if ok and type(t) == "number" then return y + 20 - t * 45 end
    return y
end

-- The tracked bones (an empty pose first, read the frame after) and the hands' sides.
function BRK.capture(b)
    if b.tail then return end
    b.capture = b.capture + 1
    if (not b.posed and not b.stumps) or b.capture > 30 then
        b.tail = BRK.canonTail(b)
        BRK.log("tail bones not read: the measured lie is used")
        return
    end
    if b.capture == 1 or b.capture % 5 == 0 then pcall(wum.render.wormPose, b.slot, { frames = 8 }) end
    if b.capture == 1 then return end
    local ok, bones = pcall(wum.render.wormBones, b.slot)
    if not ok or type(bones) ~= "table" then return end
    local pts = BRK.readTail(b, bones)
    local fx, fy, fz = U.vx(bones.feet)
    if fx then b.feet = { fx, fy, fz } end
    local lx, _, lz = U.vx(bones.wrist_left)
    local rx, _, rz = U.vx(bones.wrist_right)
    if lx and rx then
        local r = b.r
        b.leftIsRight = ((lx - rx) * r[1] + (lz - rz) * r[3]) > 0
    end
    BRK.headOffsets(b, bones)
    if pts then
        b.tail = pts
        local j, t3 = pts[1], pts[4]
        BRK.log("tail bones: junction %.1f,%.1f,%.1f tip %.1f,%.1f,%.1f (feet %.1f,%.1f,%.1f) left hand on the %s",
            j[1], j[2], j[3], pts[5][1], pts[5][2], pts[5][3], b.feet[1], b.feet[2], b.feet[3], b.leftIsRight and "right" or "left")
        local _ = t3
    else
        BRK.log("tail bones not usable: the measured lie is used")
        b.tail = BRK.canonTail(b)
    end
end

function BRK.hands(b, spec, Lp, Rp)
    if b.leftIsRight then Lp, Rp = Rp, Lp end
    spec.leftHand = { target = { Lp[1], Lp[2], Lp[3] } }
    spec.rightHand = { target = { Rp[1], Rp[2], Rp[3] } }
end

-- Where the hands would be (the measured wrists of an upright worm) on the posed body.
function BRK.natHands(b, p, h, mv)
    local K = BRK.K
    return BRK.bodyPt(b, -K.HAND_S, K.HAND_UP, K.HAND_F, p, h, mv), BRK.bodyPt(b, K.HAND_S, K.HAND_UP, K.HAND_F, p, h, mv)
end

-- The heave curve: 0 at rest, 1 at the top of a pull (fast in, slow out), summed over the technique's heaves.
function BRK.pull(T, beats)
    local k = 0
    for _, hk in ipairs(beats) do
        local s = (T - hk) / 50
        if s > 0 and s < 1.1 then
            if s < 0.22 then k = max(k, U.smooth(s / 0.22)) else k = max(k, 1 - U.outBack((s - 0.22) / 0.85)) end
        end
    end
    return U.clamp(k, -0.25, 1)
end

-- Rend. Returns the pose spec and the stone tail's place (grip point, turned columns) for the frame.
function BRK.stageRend(b, T)
    local tear = b.tear
    local u = T / 50
    local yawDeg = b.yaw * 180 / pi
    -- the turn: from the worm's own yaw round to face its stone tail (the short way)
    if not b.faceTail then
        local want = math.atan(b.axis[1], b.axis[3])
        local d = (want - b.yaw + pi) % (2 * pi) - pi
        b.faceTail = d
        BRK.log("rend turn %.0f degrees to face the tail", d * 180 / pi)
    end
    local turnK = U.smoother((T - 20) / 40)
    local h = b.yaw + b.faceTail * turnK
    local pitch, mv = 0, { 0, 0, 0 }
    local bend = U.smooth((T - 50) / 30)
    local spec = { frames = 4, body = { heading = yawDeg + b.faceTail * 180 / pi * turnK } }
    local pts = b.tail
    local grip = b.gripW
    local hold = nil
    if T < tear then
        pitch = 30 * bend - 48 * BRK.pull(T, b.spec.heaves)
        spec.sliders = { HeadRotX = 1 + 0.4 * bend, TailAngle = 1 }
        local L0, R0 = BRK.natHands(b, pitch, h, mv)
        local ax, az = b.axis[1], b.axis[3]
        local sx, sz = -az, ax
        local gl = { grip[1] - sx * 2.3, grip[2] + 1.6, grip[3] - sz * 2.3 }
        local gr = { grip[1] + sx * 2.3, grip[2] + 1.6, grip[3] + sz * 2.3 }
        local k = U.smooth((T - 55) / 25)
        BRK.hands(b, spec, bv(L0, gl, k), bv(R0, gr, k))
        hold = { at = grip, cols = BRK_I, lift = 0.12 * BRK.pull(T, b.spec.heaves) }
    else
        -- the snap: the fall back, the swing overhead, the throw
        local s = T - tear
        local thr = (b.spec.throw or tear + 80) - tear
        if s < 15 then pitch = -70 * U.outCubic(s / 15)
        elseif s < 30 then pitch = -70
        elseif s < thr - 10 then pitch = -70 + 45 * U.smooth((s - 30) / (thr - 40))
        elseif s < thr + 8 then pitch = -25 + 50 * U.smooth((s - (thr - 10)) / 18)
        else pitch = 25 * (1 - U.smooth((s - thr - 8) / 45)) end
        spec.sliders = { HeadRotX = 1.1, TailAngle = 1 }
        -- the hands carry the tail: in front of the chest while falling back, overhead in the wind-up, then forward
        local held = BRK.bodyPt(b, 0, 10, 6, pitch, h, mv)
        if s >= 30 and s < thr then held = bv(held, BRK.bodyPt(b, 0, 17, -1, pitch, h, mv), U.smooth((s - 30) / 25)) end
        local L0, R0 = BRK.natHands(b, pitch, h, mv)
        if s < thr then
            local r = BRK.frame(h)
            BRK.hands(b, spec, { held[1] - r[1] * 2.3, held[2], held[3] - r[3] * 2.3 }, { held[1] + r[1] * 2.3, held[2], held[3] + r[3] * 2.3 })
            -- the tail: its grip in the hands, tipping up as the worm falls back, pointing back over the head in the wind-up
            local ax, az = b.axis[1], b.axis[3]
            local kx, kz = -az, ax       -- across the tail (horizontal)
            local ang = 0.6 * U.smooth(s / 15) + 1.7 * U.smooth((s - 30) / 30)
            hold = { at = held, cols = BRK.turn(BRK_I, kx, 0, kz, ang), axis = { kx, 0, kz }, ang = ang }
        else
            local back = U.smooth((s - thr) / 20)
            local lh = bv(BRK.bodyPt(b, -2.3, 16, 4, pitch, h, mv), L0, back)
            local rh = bv(BRK.bodyPt(b, 2.3, 16, 4, pitch, h, mv), R0, back)
            BRK.hands(b, spec, lh, rh)
        end
    end
    spec.body.pitch = pitch
    spec.body.move = mv
    if b.posed ~= true then spec = nil end
    local _ = u
    return spec, hold
end

-- Heave. The tail stays attached (the engine's own) until the tear; then the stump, and the stone stands up behind.
function BRK.stageHeave(b, T)
    local tear = b.tear
    local brace = U.smooth((T - 25) / 40)
    local pk = BRK.pull(T, b.spec.heaves)
    local f = b.f
    local mv = { 0, 0, 0 }
    -- the two heaves move the body forward and up (2 then 4 units), held half way between them
    local beats = b.spec.heaves
    local push = 0
    for i, hk in ipairs(beats) do
        local amt = i == 1 and 2 or 4
        local s = (T - hk) / 50
        if s > 0 then push = max(push, amt * (s < 0.3 and U.outCubic(s / 0.3) or (1 - 0.5 * U.smooth((s - 0.3) / 0.8)))) end
    end
    local pitch = 38 * brace + 8 * pk
    local spring = 0
    if T >= tear then
        local s = (T - tear) / 15
        spring = U.outBack(s)
        pitch = (38 + 8 * pk) * (1 - U.smooth(s)) - 12 * sin(pi * U.sat(s))
    end
    local fwd = push * (1 - spring) + 12 * spring
    local up = push * 0.5 * (1 - spring) + 4 * sin(pi * U.sat((T - tear) / 18)) * (T >= tear and 1 or 0)
    mv = { f[1] * fwd, up, f[3] * fwd }
    local spec = { frames = 4, body = { pitch = pitch, move = mv } }
    spec.sliders = { TailLag = 1 + 0.8 * brace * (T < tear and 1 or 0), HeadRotX = 1 - 0.25 * brace }
    local L0, R0 = BRK.natHands(b, pitch, b.yaw, mv)
    if T < tear then
        if not b.plant then
            local r = b.r
            local F = b.feet
            local function plant(sgn)
                local x, z = F[1] + f[1] * 10 + r[1] * 3.6 * sgn, F[3] + f[3] * 10 + r[3] * 3.6 * sgn
                return { x, BRK.ground(x, F[2], z) + 0.8, z }
            end
            b.plant = { plant(-1), plant(1) }
        end
        local k = U.smooth((T - 30) / 30)
        BRK.hands(b, spec, bv(L0, b.plant[1], k), bv(R0, b.plant[2], k))
    else
        BRK.hands(b, spec, L0, R0)
    end
    if b.posed ~= true then spec = nil end
    return spec
end

-- The stone during Heave: hidden until the tear (the engine draws the real tail), then stood up about its tip.
function BRK.heaveStone(b, T)
    if T < b.tear then return nil end
    local k = U.outBack(U.sat((T - b.tear) / 18))
    local ax, az, ang = BRK.standing(b, b.tail, k)
    return { cols = BRK.turn(BRK_I, ax, 0, az, ang), piv = b.tube.tip,
             at = { b.tube.origin[1] + b.tube.tip[1], b.tube.origin[2] + b.tube.tip[2] - 1.2 * k, b.tube.origin[3] + b.tube.tip[3] } }
end

-- ---------------------------------------------------------------- Gnaw and Shard
-- The mouth (the lip bones' centre) and the neck (the head group's pivot) of this worm in its own frame from the feet,
-- read from the unposed bones at the capture. Kept only when they look like a standing worm's.
BRK.LIPS = { "upperlip_left", "upperlip_right", "bottomlip", "bottomlip_left", "bottomlip_right", "mouthmiddle_left", "mouthmiddle_right" }
function BRK.lips(bones)
    local sx, sy, sz, n = 0, 0, 0, 0
    for _, k in ipairs(BRK.LIPS) do
        local x, y, z = U.vx(bones[k])
        if x then sx, sy, sz, n = sx + x, sy + y, sz + z, n + 1 end
    end
    if n < 3 then return nil end
    return { sx / n, sy / n, sz / n }
end
function BRK.headOffsets(b, bones)
    if b.mouthL or b.headRead then return end
    b.headRead = true
    local fx, fy, fz = U.vx(bones.feet)
    local hx, hy, hz = U.vx(bones.head)
    local mo = BRK.lips(bones)
    if not (fx and hx and mo) then return end
    local r, _, f = BRK.frame(b.yaw)
    local function loc(x, y, z)
        local dx, dy, dz = x - fx, y - fy, z - fz
        return { dx * r[1] + dz * r[3], dy, dx * f[1] + dz * f[3] }
    end
    local m, h = loc(mo[1], mo[2], mo[3]), loc(hx, hy, hz)
    local ok = m[2] > h[2] + 2 and m[2] < 16 and abs(m[1]) < 4 and m[3] > -2 and h[2] > -1
    if ok then b.mouthL, b.neckL = m, h end
    BRK.log("head offsets: mouth %.1f %.1f %.1f neck %.1f %.1f %.1f%s", m[1], m[2], m[3], h[1], h[2], h[3], ok and "" or " (rejected: measured constants)")
end

-- Euler angles {pitch, yaw, roll} in degrees, in the palette's convention (roll about Z, then pitch about X, then yaw
-- about Y, world axes), of the rotation whose columns (the images of x, y and z) are `cols`.
function BRK.euler(cols)
    local cx, cy, cz = cols[1], cols[2], cols[3]
    return { math.asin(U.clamp(cz[2], -1, 1)) * 180 / pi, math.atan(cz[1], cz[3]) * 180 / pi, math.atan(cx[2], cy[2]) * 180 / pi }
end
function BRK.mulv(cols, v)
    return { cols[1][1] * v[1] + cols[2][1] * v[2] + cols[3][1] * v[3], cols[1][2] * v[1] + cols[2][2] * v[2] + cols[3][2] * v[3],
             cols[1][3] * v[1] + cols[2][3] * v[2] + cols[3][3] * v[3] }
end
-- A nod at the neck: the head's up tipped toward the facing at heading h by `deg` (negative lifts it back).
function BRK.nod(h, deg) return BRK.turn(BRK_I, cos(h), 0, -sin(h), deg * pi / 180) end

-- The head group turned by `cols` about the neck P (world), then moved so the mouth M (world, where the body left it)
-- lands on `target`, k of the way. Returns the palette edit and the mouth's place.
function BRK.headTo(cols, P, M, target, k)
    local rd = BRK.mulv(cols, { M[1] - P[1], M[2] - P[2], M[3] - P[3] })
    local m1 = { P[1] + rd[1], P[2] + rd[2], P[3] + rd[3] }
    local mv = { 0, 0, 0 }
    if target and k > 0 then mv = { (target[1] - m1[1]) * k, (target[2] - m1[2]) * k, (target[3] - m1[3]) * k } end
    return { rot = BRK.euler(cols), pivot = { P[1], P[2], P[3] }, move = mv }, { m1[1] + mv[1], m1[2] + mv[2], m1[3] + mv[3] }
end

-- The neck and mouth of the posed body (pitch p, heading h).
function BRK.headPts(b, p, h, mv)
    local n, m = b.neckL or BRK.K.NECK, b.mouthL or BRK.K.MOUTH
    return BRK.bodyPt(b, n[1], n[2], n[3], p, h, mv), BRK.bodyPt(b, m[1], m[2], m[3], p, h, mv)
end

-- The stone tail as it lay (b.tail): the point s units along it from the junction, its radius there and its direction.
function BRK.along(pts, s)
    local R = BRK.K.RAD
    local acc = 0
    for i = 2, #pts do
        local a, c = pts[i - 1], pts[i]
        local dx, dy, dz, l = bnorm(c[1] - a[1], c[2] - a[2], c[3] - a[3])
        if acc + l >= s or i == #pts then
            local k = U.sat((s - acc) / max(1e-4, l))
            return bv(a, c, k), (R[i - 1] or 1) + ((R[i] or 1) - (R[i - 1] or 1)) * k, { dx, dy, dz }
        end
        acc = acc + l
    end
    return pts[1], R[1], { 0, 0, 1 }
end
-- How far p is outside the stone tail's surface (negative: inside it), and the length along the tail of the nearest
-- point. The tail as it lay, the radii unlumped.
function BRK.tailGap(pts, p)
    local R = BRK.K.RAD
    local best, bs, acc = 1e9, 0, 0
    for i = 2, #pts do
        local a, c = pts[i - 1], pts[i]
        local ux, uy, uz, l = bnorm(c[1] - a[1], c[2] - a[2], c[3] - a[3])
        local t = U.clamp((p[1] - a[1]) * ux + (p[2] - a[2]) * uy + (p[3] - a[3]) * uz, 0, l)
        local q = { a[1] + ux * t, a[2] + uy * t, a[3] + uz * t }
        local d = sqrt((p[1] - q[1]) ^ 2 + (p[2] - q[2]) ^ 2 + (p[3] - q[3]) ^ 2)
        local rad = (R[i - 1] or 1) + ((R[i] or 1) - (R[i - 1] or 1)) * (t / max(1e-4, l))
        if d - rad < best then best, bs = d - rad, acc + t end
        acc = acc + l
    end
    return best, bs
end

-- The turn round to the tail (Rend and Gnaw) or side-on to it (Shard, `side` radians off the tail), the short way.
function BRK.turnTo(b, side)
    if b.turnBy then return b.turnBy end
    local want = math.atan(b.axis[1], b.axis[3]) + (side or 0)
    b.turnBy = (want - b.yaw + pi) % (2 * pi) - pi
    BRK.log("%s turn %.0f degrees (%s)", b.tech, b.turnBy * 180 / pi, side and string.format("tail %.0f degrees off the facing", side * 180 / pi) or "to face the tail")
    return b.turnBy
end

-- Gnaw. The worm turns to its stone tail and its hands lift the tail (turned up about the junction) to its mouth; it
-- leans over it (a lean at the feet and a nod at the neck) and its head is carried so the mouth sits on top of the tail;
-- it chews (a 3 Hz nod, the teeth bared, a bite at each heave), twists the head (two crunches), the tail parts at the
-- tear (it drops back to the ground and slides away from the junction) and it spits the mouthful.
-- Returns the pose spec and the stone tail's place.
BRK.GNAW = { pitch = 24, nod = 22, lift = 0.42 }
-- The tail turned up by `ang` radians about the horizontal axis across it through the junction: a world point's place.
function BRK.lifted(b, p, ang)
    local j = b.tail[1]
    local v = brot({ p[1] - j[1], p[2] - j[2], p[3] - j[3] }, -b.axis[3], 0, b.axis[1], ang)
    return { j[1] + v[1], j[2] + v[2], j[3] + v[3] }
end
function BRK.stageGnaw(b, T)
    local sp, tear, K = b.spec, b.tear, BRK.GNAW
    local h = b.yaw + BRK.turnTo(b) * U.smoother((T - 20) / 40)
    local curl = U.smooth((T - 50) / 35)
    local rel = T >= tear and U.smooth((T - tear - 8) / 70) or 0
    local pitch = K.pitch * curl * (1 - rel)
    local nod = K.nod * curl * (1 - rel)
    local c0, c1 = sp.chew[1], sp.chew[2]
    local chew = 0
    if T > c0 and T < c1 then
        local env = U.smooth((T - c0) / 15) * U.smooth((c1 - T) / 15)
        chew = sin(2 * pi * 3 * (T - c0) / 50) * env
        nod = nod + 12 * chew
    end
    local bite = BRK.pull(T, sp.heaves)
    nod = nod + 7 * bite
    pitch = pitch + 4 * bite
    if T >= tear then nod = nod - 22 * sin(pi * U.sat((T - tear) / 26)) end   -- the head jerks back as the tail parts
    local tw = 0
    if T >= sp.twist and T < tear + 20 then
        tw = 55 * sin(pi * (T - sp.twist) / 30) * U.smooth((T - sp.twist) / 6) * (T < tear and 1 or (1 - U.smooth((T - tear) / 20)))
    end
    -- the tail lifted to the mouth by the hands (and pulled at each bite), dropped at the tear
    local lift = K.lift * U.smooth((T - 58) / 28) * (1 + 0.15 * bite)
    if T >= tear then lift = K.lift * (1 - U.smooth((T - tear) / 9)) end
    b.liftAng = lift
    local P, M = BRK.headPts(b, pitch, h)
    local cols = BRK.nod(h, nod)
    if abs(tw) > 0.01 then
        local ax, ay, az = bnorm(table.unpack(BRK.mulv(cols, { M[1] - P[1], M[2] - P[2], M[3] - P[3] })))
        cols = BRK.turn(cols, ax, ay, az, tw * pi / 180)
    end
    -- the bite: the point along the lifted tail under the leaning mouth, on its top (found once)
    if not b.biteS then
        local hf = b.yaw + b.turnBy
        local Pf, Mf = BRK.headPts(b, K.pitch, hf)
        local _, mf = BRK.headTo(BRK.nod(hf, K.nod), Pf, Mf, nil, 0)
        local bestS, bestD = 2, 1e9
        local len = 0
        for i = 2, #b.tail do len = len + sqrt((b.tail[i][1] - b.tail[i - 1][1]) ^ 2 + (b.tail[i][3] - b.tail[i - 1][3]) ^ 2) end
        for s = 1.5, max(2, len * 0.55), 0.5 do
            local q, rad = BRK.along(b.tail, s)
            local top = BRK.lifted(b, { q[1], q[2] + rad + 0.5, q[3] }, K.lift)
            local d = (top[1] - mf[1]) ^ 2 + (top[2] - mf[2]) ^ 2 + (top[3] - mf[3]) ^ 2
            if d < bestD then bestS, bestD = s, d end
        end
        b.biteS = bestS
        BRK.log("gnaw bite %.1f along the tail (the leaning mouth falls %.1f units from it)", bestS, sqrt(bestD))
    end
    local q0, rad0 = BRK.along(b.tail, b.biteS)
    b.bite = BRK.lifted(b, { q0[1], q0[2] + rad0 + 0.5 + 0.6 * max(0, chew), q0[3] }, lift)
    local carry = U.smooth((T - 55) / 30) * (1 - U.smooth((T - tear) / 14))
    local edit, mouth = BRK.headTo(cols, P, M, b.bite, carry)
    b.mouth = mouth
    -- the hat and the like stay where the head was under a palette head edit (CPU skinning): hidden while carried
    local spec = { frames = 4, body = { heading = h * 180 / pi, pitch = pitch }, head = edit,
                   hide = { attachments = carry > 0.02 and "hide" or "follow" },
                   sliders = { Teeth = 1 + U.smooth((T - 60) / 20) * (1 - rel) * (1 - 0.35 * max(0, -chew)) } }
    -- the hands hold the lifted tail to the mouth, either side of it a little toward the tip
    local L0, R0 = BRK.natHands(b, pitch, h)
    local hk = U.smooth((T - 52) / 25) * (1 - U.smooth((T - tear) / 20))
    local q, rad, d = BRK.along(b.tail, b.biteS + 3.4)
    local sx, sz = -d[3], d[1]
    local Lt = BRK.lifted(b, { q[1] - sx * rad * 0.85, q[2] + rad * 0.35, q[3] - sz * rad * 0.85 }, lift)
    local Rt = BRK.lifted(b, { q[1] + sx * rad * 0.85, q[2] + rad * 0.35, q[3] + sz * rad * 0.85 }, lift)
    -- the left hand in BRK.hands is on the worm's -r side: give it the tail's side nearer it
    local r = BRK.frame(h)
    if (Lt[1] - Rt[1]) * r[1] + (Lt[3] - Rt[3]) * r[3] > 0 then Lt, Rt = Rt, Lt end
    BRK.hands(b, spec, bv(L0, Lt, hk), bv(R0, Rt, hk))
    -- the stone, turned up about the junction (the tube's own origin); after the tear also parted from it
    local lc = BRK.turn(BRK_I, -b.axis[3], 0, b.axis[1], lift)
    local hold = { at = b.tail[1], piv = { 0, 0, 0 }, cols = lc }
    if T >= tear then
        local k = U.outCubic(U.sat((T - tear) / 15))
        local j = b.tail[1]
        hold = { at = { j[1] + b.axis[1] * 2.8 * k, j[2] - 0.7 * k, j[3] + b.axis[3] * 2.8 * k }, piv = { 0, 0, 0 },
                 cols = BRK.turn(lc, -b.axis[3], 0, b.axis[1], 0.09 * k) }
    end
    if b.posed ~= true then spec = nil end
    return spec, hold
end

-- The torn stone tail lying parted from the junction: k 0..1 of a slide toward the tip, a drop and a small roll.
function BRK.parted(b, k)
    local ax, az = b.axis[1], b.axis[3]
    local g = b.gripW
    return { at = { g[1] + ax * 2.8 * k, g[2] - 0.7 * k, g[3] + az * 2.8 * k }, cols = BRK.turn(BRK_I, -az, 0, ax, 0.09 * k) }
end

-- Gnaw's spit: a mouthful of sand and stone flying from the mouth; it bursts to sand where it lands.
function BRK.spit(b)
    local m = b.mouth or BRK.bodyPt(b, 0, 9.5, 5, 0, b.yaw)
    local _, _, fw = BRK.frame(b.yaw + (b.turnBy or 0))
    local tb = BRK.tube({ { m[1], m[2], m[3] }, { m[1] + fw[1] * 1.8, m[2] + 0.6, m[3] + fw[3] * 1.8 } }, { 1.4, 0.7 }, 2, b.id * 7.7, BRK.capColour())
    PT.burst({ x = m[1], y = m[2], z = m[3], gy = m[2] - 8 }, 0.12)
    AU.play("crunch", 0.6, 1.4, { x = m[1], y = m[2], z = m[3] })
    if not tb then return end
    BRK.fling({ mesh = tb.mesh, piv = { 0, 0, 0 }, at = { m[1], m[2], m[3] }, cols = BRK_I, v = { fw[1] * 46 + U.rand(-6, 6), 34, fw[3] * 46 + U.rand(-6, 6) },
                spin = { -fw[3], 0, fw[1] }, w = 9, slot = b.slot, kind = "spit", onHit = function(p) BRK.shatter(p, 0.3) end })
    BRK.log("gnaw spit from %.1f,%.1f,%.1f", m[1], m[2], m[3])
end

-- A free-flying piece (Gnaw's spit, Shard's glass): BRK.flying draws it, it falls under gravity and tumbles, and its
-- onHit runs where it lands.
function BRK.fling(f)
    f.age = 0
    BRK.flying[#BRK.flying + 1] = f
    return f
end

-- The glass shard: a thin three-sided prism, the grip at the origin, the blade along -y to a point 9.5 units down.
function BRK.shardMesh()
    if not wum.draw.newMesh then return nil end
    local v, idx = {}, {}
    local C = BRK.K.GLASS
    local function put(x, y, z, nx, ny, nz, a)
        local n = #v
        v[n + 1], v[n + 2], v[n + 3], v[n + 4], v[n + 5], v[n + 6] = x, y, z, nx, ny, nz
        v[n + 7], v[n + 8], v[n + 9], v[n + 10], v[n + 11], v[n + 12] = 0.5, 0.5, C[1], C[2], C[3], a
        return n / 12 + 1
    end
    -- three ridges, a little irregular, from the grip (y 1.2) through the widest (y -1.5) to the point (y -7.5)
    local ring = { { -0.95, 0.0 }, { 0.85, -0.22 }, { 0.05, 0.38 } }
    local ys, ws = { 1.6, -2.0 }, { 0.75, 1.4 }
    local top, mid = {}, {}
    for i, q in ipairs(ring) do
        local nx, nz = bnorm(q[1], 0, q[2])
        top[i] = put(q[1] * ws[1], ys[1], q[2] * ws[1], nx, 0.3, nz, 0.75)
        mid[i] = put(q[1] * ws[2], ys[2], q[2] * ws[2], nx, 0.1, nz, 0.85)
    end
    local tip = put(0.1, -9.5, 0.02, 0, -1, 0, 0.95)
    local cap = put(0, 1.9, 0.05, 0, 1, 0, 0.6)
    for i = 1, 3 do
        local j = i % 3 + 1
        idx[#idx + 1], idx[#idx + 2], idx[#idx + 3] = top[i], mid[i], top[j]
        idx[#idx + 1], idx[#idx + 2], idx[#idx + 3] = top[j], mid[i], mid[j]
        idx[#idx + 1], idx[#idx + 2], idx[#idx + 3] = mid[i], tip, mid[j]
        idx[#idx + 1], idx[#idx + 2], idx[#idx + 3] = top[i], top[j], cap
    end
    local ok, h = pcall(wum.draw.newMesh, v, idx, "pntc")
    if not ok or not h then U.warn("sandtide: shard mesh: " .. tostring(h)); return nil end
    return h
end
BRK.GLASS_OPTS = { lit = true, ambient = 0.75, cull = false, depthWrite = false, blend = "alpha" }

-- Columns that point the shard's blade (local -y) along `dir`, its flat face across `across`.
function BRK.bladeCols(dir, across)
    local dx, dy, dz = bnorm(dir[1], dir[2], dir[3])
    local cy = { -dx, -dy, -dz }
    local d = across[1] * cy[1] + across[2] * cy[2] + across[3] * cy[3]
    local ax, ay, az = bnorm(across[1] - cy[1] * d, across[2] - cy[2] * d, across[3] - cy[3] * d)
    local cx = { ax, ay, az }
    local cz = { cx[2] * cy[3] - cx[3] * cy[2], cx[3] * cy[1] - cx[1] * cy[3], cx[1] * cy[2] - cx[2] * cy[1] }
    return { cx, cy, cz }
end

-- Where the hourglass sits on screen, carried into the world just in front of the camera (the shard's start).
function BRK.glassStart()
    local cam = G.cam
    local px, py, pz = U.vx(cam and cam.pos)
    local fx, fy, fz = U.vx(cam and cam.fwd)
    local ux, uy, uz = U.vx(cam and cam.up)
    if not (px and fx and ux) then return nil end
    local x0, y0, s = HG.geom()
    local sx, sy = x0 + 64 * s, y0 + 96 * s
    local ny = 1 - 2 * sy / max(1, G.sh)
    local t = math.tan((tonumber(cam.fov) or 45) * pi / 360)
    local dx, dy, dz = bnorm(fx + ux * ny * t, fy + uy * ny * t, fz + uz * ny * t)
    return { px + dx * 24, py + dy * 24, pz + dz * 24 }, { sx, sy }
end

-- Glints along the shard's path and where it catches the light.
function BRK.glint(x, y, z, n, sp)
    for _ = 1, n do
        local a = math.random() * 6.28
        PT.spawn(1, x, y, z, cos(a) * U.rand(0, sp), U.rand(-sp, sp), sin(a) * U.rand(0, sp), U.rand(0.18, 0.4), U.rand(0.35, 0.8),
            0xF4FBFF, 1, 0, 0.6, 0, "additive")
    end
end

-- Shard. The glass streaks from the hourglass into the hand (fly), the worm turns side-on to its tail and leans over it,
-- the saw hand works across the cut (the stroke 2.2 Hz rising to 3.4, sinking into the cut), the other hand braces on
-- the tail; the final stroke at the tear, the tail drops, the hand winds up and the shard is flung (tear + fling).
-- The saw hand is the engine's right hand: the turn puts the tail on that side.
BRK.SHARD = { cutAt = 4.2, braceAt = 8.5 }
-- The saw hand's side: +1 when the engine's right wrist is on the worm's +r side (BRK.frame; BRK.hands' second target).
function BRK.shardSide(b)
    if not b.sawSide then b.sawSide = b.leftIsRight and -1 or 1 end
    return b.sawSide
end
function BRK.stageShard(b, T)
    local sp, tear = b.spec, b.tear
    BRK.shardSide(b)
    local h = b.yaw + BRK.turnTo(b, b.sawSide * 1.25) * U.smoother((T - 20) / 40)
    local lean = U.smooth((T - 45) / 30)
    local rel = T >= tear and U.smooth((T - tear - sp.fling) / 40) or 0
    local stroke = 0
    local saw0, saw1 = sp.saw, tear - 12
    local amp, deep = 0, 0
    if T >= saw0 and T < saw1 then
        local t, D = (T - saw0) / 50, (saw1 - saw0) / 50
        local ph = 2 * pi * (2.2 * t + 1.2 * t * t / (2 * D))
        amp = 2.0 * U.smooth((T - saw0) / 12)
        stroke = sin(ph)
        deep = U.sat((T - saw0) / (saw1 - saw0))
    elseif T >= saw1 and T < tear + 4 then
        -- the final stroke: one long pull through the cut
        amp, deep = 2.3, 1
        stroke = -cos(pi * U.sat((T - saw1) / 14))
    end
    local pitch = (24 * lean + 5 * abs(stroke) * (T < tear and 1 or 0)) * (1 - rel)
    local spec = { frames = 4, body = { heading = h * 180 / pi, pitch = pitch }, sliders = { HeadRotX = 1 + 0.35 * lean * (1 - rel) } }
    -- the cut: just along the tail from the junction (the tailCut point), on the axis; the stroke goes across it
    -- Where the tail leaves the body: the tailCut itself lies under the worm's own belly (1.6 units from its feet, the
    -- body 11 wide), and the stone is the tail's own thickness (4.3 round the tailCut), so a saw there is drawn inside
    -- the worm and the stone (look checks, st-11b L2). The shard works on the top of the stone just outside the body,
    -- sinking into the groove it cuts.
    local C, crad = BRK.along(b.tail, BRK.SHARD.cutAt)
    local ax, az = b.axis[1], b.axis[3]
    local px, pz = -az, ax
    local hgt = crad * 0.95 + 0.4 - 1.1 * deep
    b.cutTop = { C[1], C[2] + crad, C[3] }
    local saw = { C[1] + px * amp * stroke, C[2] + hgt, C[3] + pz * amp * stroke }
    b.junction = { C[1], C[2], C[3] }
    local L0, R0 = BRK.natHands(b, pitch, h)
    if b.sawSide < 0 then L0, R0 = R0, L0 end     -- R0: the saw hand's rest, L0: the other's
    local hk = U.smooth((T - 52) / 30)
    local sawT
    if b.posed ~= true then
        sawT = R0                                   -- upright: the shard stays in the resting hand
    elseif T < tear then
        sawT = bv(R0, saw, hk)
    else
        -- the wind-up over the shoulder, then the fling and back to rest
        local up = BRK.bodyPt(b, b.sawSide * 4.5, 15, -2.5, pitch, h)
        local s = (T - tear) / sp.fling
        sawT = s < 1 and bv(b.lastSaw or saw, up, U.smooth(s)) or bv(BRK.bodyPt(b, b.sawSide * 3, 12, 8, pitch, h), R0, U.smooth((T - tear - sp.fling - 6) / 25))
    end
    if T < tear then b.lastSaw = saw end
    local q, rad = BRK.along(b.tail, BRK.SHARD.braceAt)
    local brace = { q[1] - px * b.sawSide * rad * 0.3, q[2] + rad * 0.85, q[3] - pz * b.sawSide * rad * 0.3 }
    local braceT = bv(L0, brace, U.smooth((T - 60) / 30) * (1 - U.smooth((T - tear) / 15)))
    -- BRK.hands: (the -r side hand, the +r side hand); the saw hand is on the tail's side
    if b.sawSide > 0 then BRK.hands(b, spec, braceT, sawT) else BRK.hands(b, spec, sawT, braceT) end
    b.sawAt, b.sawAmp = sawT, amp
    -- the shard: from the hourglass into the hand, in the hand (the blade down into the cut), flung
    BRK.shardFrame(b, T, sawT, { px, 0, pz }, C)
    local hold = { at = b.gripW, cols = BRK_I }
    if T >= tear then
        local k = U.outCubic(U.sat((T - tear) / 12))
        hold = { at = { b.gripW[1] + ax * 1.4 * k, b.gripW[2] - 1.3 * k, b.gripW[3] + az * 1.4 * k }, cols = BRK.turn(BRK_I, px, 0, pz, 0.05 * k) }
    end
    if b.posed ~= true then spec = nil end
    return spec, hold
end

-- The shard's place for the frame (b.shardM, drawn by BRK.drawWorld), its flight in and its fling out.
function BRK.shardFrame(b, T, hand, across, cut)
    local sp = b.spec
    local f0, f1 = sp.fly[1], sp.fly[2]
    if T < f0 or b.shardGone then b.shardM = nil; return end
    if not b.shard then
        b.shard = { mesh = BRK.shardMesh() }
        b.shard.from, b.shard.hud = BRK.glassStart()
        if not b.shard.from then b.shard.from = { hand[1], hand[2] + 40, hand[3] } end
        AU.play("glass_crack", 0.8, 1.5)
        BRK.log("shard from the hourglass at %.1f,%.1f,%.1f (screen %s)", b.shard.from[1], b.shard.from[2], b.shard.from[3],
            b.shard.hud and string.format("%.0f,%.0f", b.shard.hud[1], b.shard.hud[2]) or "-")
    end
    local S = b.shard
    if not S.mesh then return end
    -- a saw: the blade laid across the tail from the hand, its edge dipping into the cut (a blade pointing down from the
    -- hand would be inside the stone: look check L2), toward the worm's front where the camera is
    if not S.sg then
        local _, _, fw = BRK.frame(b.yaw + (b.turnBy or 0))
        S.sg = (across[1] * fw[1] + across[3] * fw[3]) >= 0 and 1 or -1
    end
    local dir = { across[1] * S.sg * 0.92, -0.38, across[3] * S.sg * 0.92 }
    if T >= b.tear then dir = { across[1] * 0.3, -1, across[3] * 0.3 } end
    local cols = BRK.bladeCols(dir, { 0, 1, 0 })    -- the blade's wide face upright, its edge down in the cut
    local at = hand
    if T < f1 then
        -- a curve from the camera's hourglass down to the hand, spinning, a trail of glints
        local u = U.sat((T - f0) / (f1 - f0))
        local e = U.smooth(u)
        local a0 = S.from
        local mid = { (a0[1] + hand[1]) * 0.5, max(a0[2], hand[2]) + 18, (a0[3] + hand[3]) * 0.5 }
        local function bz(i) return (1 - e) * (1 - e) * a0[i] + 2 * (1 - e) * e * mid[i] + e * e * hand[i] end
        at = { bz(1), bz(2), bz(3) }
        cols = BRK.turn(cols, across[1], across[2], across[3], (1 - e) * 9)
        BRK.glint(at[1], at[2], at[3], 2, 6)
        if u >= 1 and not S.caught then S.caught = true end
    elseif not S.caught then
        S.caught = true
    end
    if S.caught and not S.caughtLogged then
        S.caughtLogged = true
        AU.play("glass_crack", 0.5, 1.9)
        BRK.glint(hand[1], hand[2], hand[3], 10, 14)
    end
    if T >= b.tear + sp.fling then
        b.shardGone = true
        b.shardM = nil
        local _, _, fw = BRK.frame(b.yaw + (b.turnBy or 0))
        BRK.fling({ mesh = S.mesh, piv = { 0, 0, 0 }, at = { at[1], at[2], at[3] }, cols = cols, v = { fw[1] * 55 + across[1] * 25, 70, fw[3] * 55 + across[3] * 25 },
                    spin = { across[1], 0.3, across[3] }, w = 11, slot = b.slot, kind = "glass", tex = false, opts = BRK.GLASS_OPTS,
                    trail = function(fl) if math.random() < 0.5 then BRK.glint(fl.at[1], fl.at[2], fl.at[3], 1, 3) end end,
                    onHit = function(p) BRK.glint(p[1], p[2] + 1, p[3], 26, 30); AU.play("glass_crack", 0.6, 1.7, { x = p[1], y = p[2], z = p[3] }) end })
        S.flung = true
        AU.play("sand_grind", 0.5, 1.6)
        BRK.log("shard flung from %.1f,%.1f,%.1f", at[1], at[2], at[3])
        return
    end
    b.shardM = BRK.model(b.shardM, cols[1], cols[2], cols[3], { 0, 0, 0 }, at)
    b.shardAt = at
    if T >= f1 and math.random() < 0.12 then BRK.glint(at[1], at[2] - 2, at[3], 1, 2) end
end

-- What the director measures while a Gnaw or a Shard plays (wormBones, every 0.2 s): Gnaw, how far the drawn mouth is
-- from the stone tail's surface over the chew and twist; Shard, how far the saw wrist is from the cut (tailCut, captured
-- at the start) over the strokes. Summarised in the log at the tear.
function BRK.measure(b, T)
    if not b.posed or G.now < (b.mAt or 0) then return end
    b.mAt = G.now + 0.2
    local m = b.meas or { n = 0, sum = 0, max = -1e9, min = 1e9, live = 0, liveMax = -1e9 }
    b.meas = m
    local ok, bones = pcall(wum.render.wormBones, b.slot)
    if not ok or type(bones) ~= "table" then return end
    local d, live = nil, nil
    if b.tech == "gnaw" and T >= b.spec.chew[1] and T < b.tear then
        local mo = BRK.lips(bones)
        local pts = b.tail
        if b.liftAng and b.liftAng ~= 0 then
            pts = {}
            for i, p in ipairs(b.tail) do pts[i] = BRK.lifted(b, p, b.liftAng) end
        end
        if mo then d = BRK.tailGap(pts, mo); live = sqrt((mo[1] - b.mouth[1]) ^ 2 + (mo[2] - b.mouth[2]) ^ 2 + (mo[3] - b.mouth[3]) ^ 2) end
    elseif b.tech == "shard" and T >= b.spec.saw and T < b.tear then
        local hand = bones.wrist_right
        local x, y, z = U.vx(hand)
        local j = b.tail[1]
        if x then
            d = sqrt((x - j[1]) ^ 2 + (y - j[2]) ^ 2 + (z - j[3]) ^ 2)
            local cx, cy, cz = U.vx(bones.tailCut)
            if cx then live = sqrt((x - cx) ^ 2 + (y - cy) ^ 2 + (z - cz) ^ 2) end
            local t = b.cutTop
            if t then
                local sd = sqrt((x - t[1]) ^ 2 + (y - t[2]) ^ 2 + (z - t[3]) ^ 2)
                m.sn, m.ss, m.smax = (m.sn or 0) + 1, (m.ss or 0) + sd, max(m.smax or 0, sd)
            end
        end
    end
    if d then
        m.n, m.sum, m.max, m.min = m.n + 1, m.sum + d, max(m.max, d), min(m.min, d)
        if live then m.live, m.liveMax = m.live + live, max(m.liveMax, live) end
    end
end
function BRK.measureLog(b)
    local m = b.meas
    if not m or m.n == 0 then BRK.log("%s measure: no samples", b.tech); return end
    if b.tech == "gnaw" then
        BRK.log("gnaw mouth on the tail: %d samples, gap to the stone's surface mean %.2f min %.2f max %.2f (drawn lips to the planned mouth mean %.2f max %.2f)",
            m.n, m.sum / m.n, m.min, m.max, m.live / m.n, m.liveMax)
    else
        BRK.log("shard saw hand (right wrist, side %d) to the cut (tailCut): %d samples, mean %.2f min %.2f max %.2f; to the live stump cap mean %.2f max %.2f",
            b.sawSide or 0, m.n, m.sum / m.n, m.min, m.max, m.live / m.n, m.liveMax)
        if m.sn then BRK.log("shard saw hand to the saw's cut (the top of the stone %.1f along from the tailCut): mean %.2f max %.2f", BRK.SHARD.cutAt, m.ss / m.sn, m.smax) end
    end
end

-- The technique fan's choice (a look-alike of the HUD fan: the aim pitch in the same bands, read every frame of the
-- armed window), logged against the technique the sim then plays.
function BRK.fanBand(aim)
    local deg = (tonumber(aim) or 0) * 180 / pi
    if deg > 40 then return "shard" elseif deg > 10 then return "heave" elseif deg > -25 then return "rend" end
    return "gnaw"
end
function BRK.fanUpdate()
    local a = BRK.arm
    if not a then return end
    if G.tick > a.tEnd + 10 then BRK.arm = nil; return end
    local w = G.byslot[a.slot]
    if w and w.aim then a.aim, a.band, a.frames = tonumber(w.aim), BRK.fanBand(w.aim), (a.frames or 0) + 1 end
end

-- ---------------------------------------------------------------- the frame
function BRK.time(b)
    if G.tick ~= b.lastTick then b.lastTick, b.frac = G.tick, 0
    else b.frac = min(0.98, b.frac + G.dt * 50) end
    local T = G.tick - b.t0 + b.frac
    if T < b.T then T = b.T end
    return T
end

function BRK.setStump(slot, on)
    if not wum.render.wormStump then return false end
    local ok, r, why = pcall(wum.render.wormStump, slot, on and { tail = true, frames = 6 } or nil)
    local res = ok and r == true
    if on and not res then
        local w = tostring(ok and why or r)
        if BRK.stumpWhy[slot] ~= w then BRK.stumpWhy[slot] = w; BRK.log("stump slot %d refused: %s", slot, w) end
    elseif on and BRK.stumpWhy[slot] ~= "ok" then
        BRK.stumpWhy[slot] = "ok"
        BRK.log("stump slot %d on", slot)
    end
    return res
end

function BRK.tearNow(b, how)
    if b.torn then return end
    b.torn = true
    b.tornT = b.T
    BRK.markFreed(b.slot, b.tech)
    BRK.log("tear id=%d slot=%d by %s at T=%.1f (sim tear tick %d, client tick %.0f, diff %.1f)", b.id, b.slot, how, b.T,
        b.t0 + b.tear, G.tick, G.tick - (b.t0 + b.tear))
    BRK.shake = max(BRK.shake, 1.3)
    BRK.flash = 1
    AU.play("tear", 1)
    AU.play("stone_crack", 0.9, 0.85)
    AU.play("dust_burst", 1, 0.9)
    local j = b.tail and b.tail[1] or b.feet
    PT.burst({ x = j[1], y = j[2], z = j[3], gy = j[2] }, 0.8)
    local ax, az = b.axis and b.axis[1] or sin(b.yaw + pi), b.axis and b.axis[3] or cos(b.yaw + pi)
    BRK.tearFx(j, { ax, 0, az })
    BRK.emit("tear", { phase = "tear", slot = b.slot, x = j[1], y = j[2], z = j[3], dx = ax, dy = 0.25, dz = az, amount = BRK.amount() })
    local fr = BRK.freed[b.slot]
    if fr then fr.tearT, fr.late = G.now, nil end
    if not BRK.gore() then
        -- the sand fallback: sand pours from the stump (a loop under it for as long as the show runs, particles after)
        BRK.pours[#BRK.pours + 1] = { slot = b.slot, untilT = G.now + 4 }
        AU.loop("trickle", "sand_trickle_loop", 1, 1, 7, BRK.trickleOwner)
    end
    if b.tech == "heave" and b.tube then
        -- the stone stays standing in the mound for the rest of the match (drawn by BRK.drawWorld from the end of the show)
        b.tube.kept = true
    end
end

function BRK.beats(b, T)
    local ev = b.ev
    local j = b.tail and b.tail[1] or b.feet
    for i, hk in ipairs(b.spec.heaves) do
        if T >= hk and not ev["h" .. i] then
            ev["h" .. i] = true
            BRK.shake = max(BRK.shake, 0.55 + 0.15 * i)
            local at = { x = j[1], y = j[2], z = j[3] }
            if b.tech == "gnaw" then AU.play("gnaw", 1, 0.9 + 0.05 * i, at)
            elseif b.tech == "shard" then AU.play("glass_saw", 1, 0.9 + 0.05 * i, at)
            else AU.play("strain", 1, 0.85 + 0.1 * i, at) end
            AU.play("stone_crack", 0.5 + 0.15 * i, 0.9 + 0.08 * i, at)
            AU.play("sand_grind", 0.45, 0.8 + 0.08 * i, at)
            BRK.emit("tear", { phase = "strain", slot = b.slot, x = j[1], y = j[2], z = j[3], k = U.sat(0.4 + 0.6 * i / #b.spec.heaves) })
            if b.tech == "gnaw" and b.mouth then
                BRK.emit("tear", { phase = "mouth", slot = b.slot, x = b.mouth[1], y = b.mouth[2], z = b.mouth[3] })
            end
            PT.burst({ x = j[1], y = j[2], z = j[3], gy = j[2] }, 0.18 + 0.08 * i)
        end
    end
    if b.tech == "gnaw" then
        for i, ck in ipairs(b.spec.crunch) do
            if T >= ck and not ev["c" .. i] then
                ev["c" .. i] = true
                local m = b.mouth or j
                BRK.shake = max(BRK.shake, 0.7)
                AU.play("crunch", 0.9, 1.05 + 0.1 * i, { x = m[1], y = m[2], z = m[3] })
                PT.burst({ x = m[1], y = m[2], z = m[3], gy = j[2] }, 0.14)
            end
        end
    elseif b.tech == "shard" and b.sawAmp and b.sawAmp > 0 and b.sawAt and T < b.tear then
        -- a rasp and sand sparks at each turn of the stroke
        local side = (b.sawAt[1] - (b.junction or j)[1]) * -b.axis[3] + (b.sawAt[3] - (b.junction or j)[3]) * b.axis[1]
        local sg = side > 0 and 1 or -1
        if b.sawSg and sg ~= b.sawSg then
            local p = b.sawAt
            AU.play("sand_grind", 0.35, 1.5 + 0.2 * math.random(), { x = p[1], y = p[2], z = p[3] })
            for _ = 1, floor(5 * CFG.fxk.parts) do
                PT.spawn(1, p[1], p[2] - 1.5, p[3], U.rand(-14, 14), U.rand(8, 26), U.rand(-14, 14), U.rand(0.3, 0.6), U.rand(0.5, 0.9),
                    0xFFE2A0, 1, -1.5, 0.3, 0, "additive")
            end
        end
        b.sawSg = sg
    end
    if T >= b.tear and not b.torn then BRK.tearNow(b, "timeline") end
    if b.torn and not ev.toll and b.hp1 and T >= b.tear + 45 and not BRK.toll[b.team] then
        ev.toll = true
        BRK.toll[b.team] = true
        BAN.show("THE SANDS TAKE THEIR TOLL", string.format("%d health lost", (b.hp0 or 0) - b.hp1), COLS.ember, 2.2)
    end
end

-- Rend's throw: the tail leaves the hands with the swing's speed and tumbles; it shatters where it meets the land.
function BRK.launch(b, hold)
    if not (b.tube and hold) then return end
    local fx, fz = b.axis and b.axis[1] or sin(b.yaw), b.axis and b.axis[3] or cos(b.yaw)
    local fl = { mesh = b.tube.mesh, piv = b.tube.grip, at = { hold.at[1], hold.at[2], hold.at[3] }, cols = hold.cols,
                 v = { fx * 62, 78, fz * 62 }, spin = { -fz, 0, fx }, w = 7.5, age = 0, slot = b.slot }
    b.tube.thrown = true
    BRK.flying[#BRK.flying + 1] = fl
    AU.play("sand_grind", 0.7, 1.35)
    BRK.log("tail thrown from %.1f,%.1f,%.1f", fl.at[1], fl.at[2], fl.at[3])
end

function BRK.updateFlying()
    for i = #BRK.flying, 1, -1 do
        local f = BRK.flying[i]
        local dt = G.dt
        f.age = f.age + dt
        local p0 = f.at
        local v = f.v
        v[2] = v[2] - BRK.K.GRAV * dt
        local p1 = { p0[1] + v[1] * dt, p0[2] + v[2] * dt, p0[3] + v[3] * dt }
        f.cols = BRK.turn(f.cols, f.spin[1], f.spin[2], f.spin[3], f.w * dt)
        local hit = nil
        if f.age > 0.12 and wum.game.landRay then
            local ok, t = pcall(wum.game.landRay, p0[1], p0[2], p0[3], p1[1], p1[2] - 2.5, p1[3])
            if ok and type(t) == "number" then hit = { p0[1] + (p1[1] - p0[1]) * t, p0[2] + (p1[2] - 2.5 - p0[2]) * t, p0[3] + (p1[3] - p0[3]) * t } end
        end
        local water = G.m and tonumber(G.m.waterLevel)
        if not hit and water and p1[2] < water then hit = { p1[1], water, p1[3] } end
        if hit or f.age > 4 then
            hit = hit or p1
            if f.onHit then f.onHit(hit, f) else BRK.shatter(hit) end
            if f.mesh then pcall(wum.draw.freeMesh, f.mesh) end
            table.remove(BRK.flying, i)
            BRK.log("%s landed at %.1f,%.1f,%.1f after %.2f s", f.kind or "tail", hit[1], hit[2], hit[3], f.age)
        else
            f.at = p1
            if f.trail then f.trail(f) end
        end
    end
end

-- The stone tail turns back to sand: grains thrown out, chips of stone, a dust cloud rolling low.
function BRK.shatter(p, size)
    size = size or 1
    local k = CFG.fxk.parts * size
    for _ = 1, floor(90 * k) do
        local a = math.random() * 6.28
        local sp = U.rand(20, 75)
        PT.spawn(1, p[1] + cos(a) * 3, p[2] + U.rand(0, 3), p[3] + sin(a) * 3, cos(a) * sp, U.rand(25, 80), sin(a) * sp,
            U.rand(1.0, 2.0), U.rand(0.6, 1.3), 0xEED09A, 0.95, -2.0, 0.35)
    end
    for _ = 1, floor(24 * k) do
        local a = math.random() * 6.28
        local sp = U.rand(30, 70)
        PT.spawn(1, p[1], p[2] + 2, p[3], cos(a) * sp, U.rand(40, 90), sin(a) * sp, U.rand(0.8, 1.4), U.rand(1.6, 2.6),
            0xB89A70, 1, -2.4, 0.2)
    end
    for _ = 1, floor(30 * k) do
        local a = math.random() * 6.28
        local sp = U.rand(8, 30)
        PT.spawn(2, p[1] + cos(a) * 5, p[2] + U.rand(0, 5), p[3] + sin(a) * 5, cos(a) * sp, U.rand(3, 14), sin(a) * sp,
            U.rand(1.8, 3.2), U.rand(8, 15), 0xD8B987, U.rand(0.4, 0.65), 0.02, 0.9, 1.8)
    end
    AU.play("crunch", size, 0.7 + 0.5 * (1 - size), { x = p[1], y = p[2], z = p[3] })
    AU.play("dust_burst", size, 0.8, { x = p[1], y = p[2], z = p[3] })
    BRK.shake = max(BRK.shake, 0.6 * size)
end

-- The camera for one frame. Returns a pose {px.., tx.., fov} or nil.
function BRK.camera(b, T)
    local P = b.plan
    if not (P and P.establish) then return nil end
    local tear, fin = b.tear, b.fin
    local name
    if T < 80 then name = "establish"
    elseif T < tear - 12 then name = "strain"
    elseif T < tear + 40 then name = "tear"
    else name = "reveal" end
    local shot = P[name] or P.establish
    if name ~= b.shotName then
        b.from, b.fromAt = b.pose, G.now
        -- a glide when the way is clear and the change is small (strain into tear and tear into reveal on the same side),
        -- otherwise a cut
        local prev = b.shotName and P[b.shotName]
        b.cut = true
        if name == "reveal" and b.pose and shot.cur and not shot.cur.top and prev and prev.cur
           and abs(((shot.cur.a - prev.cur.a + pi) % (2 * pi)) - pi) < 0.9 then
            local e2 = shot.cur.e
            b.cut = not DIR.pathClear(b.pose, { px = e2[1], py = e2[2], pz = e2[3], tx = shot.F[1], ty = shot.F[2], tz = shot.F[3] }, 0)
        end
        if name == "establish" then b.cut = false end
        b.shotName = name
        BRK.log("shot %s at T=%.0f (%s) sector %d", name, T, b.cut and "cut" or "glide", shot.cur and shot.cur.k or -9)
    end
    local c = shot.cur
    local F = shot.F
    local e = c.e
    local fov = shot.fov
    local tgt = { F[1], F[2], F[3] }
    if name == "establish" then
        -- a slow orbit, 30 degrees over the shot, at the planned height and distance
        local a = c.a + (c.top and 0 or (0.52 * U.smooth(T / 80) - 0.26))
        e = c.top and c.e or BRK.eyeOf(F, a, c.el, c.d)
    elseif name == "strain" then
        local push = 1 - 0.08 * U.smooth((T - 80) / (tear - 92))
        e = c.top and c.e or BRK.eyeOf(F, c.a, c.el, c.d * push)
    elseif name == "tear" then
        local s = T - (tear - 12)
        fov = 40 - 9 * U.outCubic(s / 12.5)
        if s > 30 then fov = fov + 8 * U.smooth((s - 30) / 12) end
    else
        -- the reveal: pull back over 1.2 s; the target follows the thrown tail (Rend) or the sprung worm (Heave)
        local s = (T - (tear + 40)) / 60
        local d = c.d * (0.55 + 0.45 * U.smoother(s))
        e = c.top and c.e or BRK.eyeOf(F, c.a, c.el, d)
        local fl = BRK.flying[1]
        if fl and fl.slot == b.slot then
            tgt = bv(tgt, fl.at, 0.45)
        elseif b.tech == "heave" then
            tgt = { F[1] + b.f[1] * 8, F[2], F[3] + b.f[3] * 8 }
        end
    end
    -- the running shot is checked where its eye is
    BRK.recheck(b, shot, e)
    local pose = { px = e[1], py = e[2], pz = e[3], tx = tgt[1], ty = tgt[2], tz = tgt[3], fov = fov }
    -- in from the game camera over 0.7 s (a wipe when land lies between)
    if name == "establish" and T < 35 then
        local g = DIR.gamePose()
        if g then
            if b.inCut == nil then b.inCut = not DIR.pathClear(g, pose, 0.3) end
            local k = T / 35
            if b.inCut then
                BRK.wipe = max(BRK.wipe, k < 0.45 and U.smooth(k / 0.45) or U.smooth((1 - k) / 0.55))
                if k < 0.45 then pose = g end
            else
                pose = DIR.lerpPose(g, pose, U.smoother(k), 0.3)
            end
        end
    elseif b.cut then
        b.cut = false
        b.from = nil
    elseif b.from and G.now - (b.fromAt or 0) < 0.6 then
        pose = DIR.lerpPose(b.from, pose, U.smoother((G.now - b.fromAt) / 0.6), 0)
    end
    return pose
end

function BRK.apply(pose)
    local sk = BRK.shake * CFG.fxk.shake * 2.6
    local ox, oy, oz = 0, 0, 0
    if sk > 0.01 then
        local t = G.now
        ox = (sin(t * 37.1) + 0.6 * sin(t * 53.7 + 1.3)) * sk
        oy = (sin(t * 41.3 + 0.7) + 0.6 * sin(t * 67.9)) * sk
        oz = (sin(t * 29.9 + 2.1) + 0.6 * sin(t * 59.3 + 0.4)) * sk
    end
    local sp = BRK.spec
    sp.pos.x, sp.pos.y, sp.pos.z = pose.px + ox, pose.py + oy, pose.pz + oz
    sp.target.x, sp.target.y, sp.target.z = pose.tx + ox * 0.4, pose.ty + oy * 0.4, pose.tz + oz * 0.4
    local dx, dy, dz = sp.pos.x - sp.target.x, sp.pos.y - sp.target.y, sp.pos.z - sp.target.z
    if dx * dx + dy * dy + dz * dz < 1 then sp.target.y = sp.target.y - 1 end
    sp.fov = U.clamp(pose.fov or 45, 10, 120)
    local ok, res, why = pcall(wum.render.cameraOverride, sp)
    if not ok or res ~= true then
        BRK.log("camera override refused: %s", tostring(ok and why or res))
        return false
    end
    BRK.camSet = true
    return true
end

-- The end of the show (the sim's "e", or the end tick): the wipe is up; the camera goes back once the next turn's camera
-- is in place (BRK.release), the pose with it.
function BRK.finish(b, why)
    if b.done then return end
    b.done = true
    if not b.torn and why ~= "abort" then BRK.tearNow(b, "end") end
    AU.stop("trickle")
    BRK.emit("tear", { phase = why == "abort" and "abort" or "end", slot = b.slot })
    local gx, gy, gz = nil, nil, nil
    if G.gcam then gx, gy, gz = U.vx(G.gcam.pos) end
    -- `ts` is the turn count when the show began: the sim's "e" and the next turn's start often reach the client in the
    -- same frame, and a count taken here then never changed, so the wipe sat out its whole 1.5 s for nothing
    BRK.rel = { b = b, at = G.now, ts = b.ts or (G.m and G.m.turnsStarted), w = BRK.wipe, gx = gx, gy = gy, gz = gz, pose = b.pose, why = why }
    if b.tube and b.tube.kept and b.tech == "heave" then
        local st = BRK.heaveStone(b, b.tear + 40)
        if st then BRK.stubs[#BRK.stubs + 1] = { mesh = b.tube.mesh, m = BRK.model(nil, st.cols[1], st.cols[2], st.cols[3], st.piv, st.at), slot = b.slot } end
    elseif b.tube and not b.tube.thrown and b.tube.mesh and b.torn and (b.tech == "gnaw" or b.tech == "shard") then
        -- the tail stays lying where it parted, for the rest of the match
        b.tube.kept = true
        local h = (b.posed and b.lastHold) or BRK.parted(b, 1)
        BRK.stubs[#BRK.stubs + 1] = { mesh = b.tube.mesh, m = BRK.model(nil, h.cols[1], h.cols[2], h.cols[3], h.piv or b.tube.grip, h.at), slot = b.slot }
    elseif b.tube and not b.tube.thrown and b.tube.mesh then
        if b.torn and b.tech == "rend" then
            -- never thrown (the camera off, or an early end): the tail stays where it fell
            b.tube.kept = true
            BRK.stubs[#BRK.stubs + 1] = { mesh = b.tube.mesh, m = BRK.model(nil, BRK_I[1], BRK_I[2], BRK_I[3], { 0, 0, 0 }, b.tube.origin), slot = b.slot }
        else
            pcall(wum.draw.freeMesh, b.tube.mesh)
        end
    end
    if b.shard and b.shard.mesh and not b.shard.flung then pcall(wum.draw.freeMesh, b.shard.mesh); b.shard.mesh = nil; b.shardM = nil end
    if b.torn and b.tech ~= "heave" and b.stumps then BRK.finalStone({ tech = "rend", tail = b.tail, slot = b.slot, id = b.id, feet = b.feet, yaw = b.yaw }) end
    BRK.log("show over (%s) at T=%.1f, client tick %.0f", why, b.T, G.tick)
end

function BRK.abort(b, why)
    if b.done then return end
    if not b.torn and b.posed then
        -- the tail never came off: no stump, no stone
        pcall(wum.render.wormStump, b.slot, nil)
    end
    BRK.finish(b, "abort")
    BRK.rel.why = "abort " .. tostring(why)
    local n, keys = 0, {}
    for k in pairs(AU.loops) do n, keys[#keys + 1] = n + 1, tostring(k) end
    BRK.log("abort id=%d (%s): break-out loop stopped=%s, loops still playing=%d (%s)", b.id, tostring(why),
        tostring(AU.loops.trickle == nil), n, table.concat(keys, ","))
    if not b.torn then BRK.freed[b.slot] = nil end
end

-- The hand-back: the wipe is held over the last pose until the next turn started (+0.12 s), the game camera moved, or
-- 1.5 s; then the override and the pose are let go under it, and the wipe lifts over 0.4 s.
function BRK.release()
    local r = BRK.rel
    if not r.out then
        r.w = min(1, (r.w or 0) + G.dt / 0.2)
        BRK.wipe = r.w
        if r.pose and BRK.camSet then BRK.apply(r.pose) end
        if r.b.lastSpec then pcall(wum.render.wormPose, r.b.slot, r.b.lastSpec) end
        if wum.render.hideHud then pcall(wum.render.hideHud, 4) end
        local ts = G.m and G.m.turnsStarted
        if ts ~= r.ts and not r.tsAt then r.tsAt = G.now end
        local moved = false
        if r.gx and G.gcam then
            local x, y, z = U.vx(G.gcam.pos)
            if x then moved = (x - r.gx) ^ 2 + (y - r.gy) ^ 2 + (z - r.gz) ^ 2 > 60 * 60 end
        end
        if r.w >= 1 and ((r.tsAt and G.now - r.tsAt > 0.12) or moved or G.now - r.at > 1.5) then
            if BRK.camSet then pcall(wum.render.cameraOverride, nil) end
            BRK.camSet = false
            pcall(wum.render.wormPose, r.b.slot, nil)
            if wum.render.hideHud then pcall(wum.render.hideHud, 0) end
            r.out = G.now
            BRK.cur = nil
            BRK.log("camera handed back after %.2f s (%s)", G.now - r.at,
                (r.tsAt and "turn started") or (moved and "game camera moved") or "timeout")
        end
    else
        local e = (G.now - r.out) / 0.4
        BRK.wipe = 1 - U.smooth(e)
        if e >= 1 then BRK.rel, BRK.wipe = nil, 0 end
    end
end

function BRK.update()
    -- the stumps of every freed worm, every frame, for the rest of the match
    for slot in pairs(BRK.freed) do BRK.setStump(slot, true) end
    BRK.trailUpdate()
    local b = BRK.cur
    if b and b.swapped and not b.torn and not b.done then BRK.setStump(b.slot, true) end
    BRK.shake = BRK.shake * exp(-G.dt * 3.2)
    BRK.flash = max(0, BRK.flash - G.dt / 0.15)
    if not BRK.rel then BRK.wipe = 0 end    -- set again below, each frame a wipe runs
    BRK.updateFlying()
    BRK.fanUpdate()
    if BRK.co then
        local ok, err = coroutine.resume(BRK.co)
        if not ok then U.warn("sandtide: brk planner: " .. tostring(err)); BRK.co = nil
        elseif coroutine.status(BRK.co) == "dead" then BRK.co = nil end
    end
    if BRK.rel then
        BRK.letter = max(0, BRK.letter - G.dt * 2)
        BRK.release()
        return
    end
    if not b then
        BRK.letter = max(0, BRK.letter - G.dt * 2)
        return
    end
    local T = BRK.time(b)
    b.T = T
    BRK.capture(b)
    BRK.beats(b, T)
    BRK.letter = BRK.letter + (1 - BRK.letter) * min(1, G.dt * 4)
    if T >= BRK.K.HIDE and wum.render.hideHud then pcall(wum.render.hideHud, 4) end
    if b.tail and not b.axis then
        local j, tip = b.tail[1], b.tail[#b.tail]
        local dx, _, dz = bnorm(tip[1] - j[1], 0, tip[3] - j[3])
        b.axis = { dx, 0, dz }
    end
    -- the stone tail mesh: built once the bones are read
    if b.tail and not b.tube and not b.tubeTried and b.stumps then
        b.tubeTried = true
        b.tube = BRK.tube(b.tail, BRK.K.RAD, BRK.K.RINGS, b.slot * 3.1 + b.id, BRK.capColour())
        if b.tube then
            local g = b.tube.grip
            b.gripW = { b.tube.origin[1] + g[1], b.tube.origin[2] + g[2], b.tube.origin[3] + g[3] }
        end
    end
    -- Rend, Gnaw and Shard swap the engine's tail for the stone one when the body starts to turn (the stone stays where
    -- it lay)
    if b.tech ~= "heave" and b.posed and b.tube and not b.swapped and T >= (b.spec.swap or 20) then
        b.swapped = BRK.setStump(b.slot, true)
    end
    -- the staging
    local spec, hold = nil, nil
    if b.tech == "rend" and b.gripW and b.posed and b.swapped then
        spec, hold = BRK.stageRend(b, T)
        if hold then b.lastHold = hold end
        if b.torn and b.lastHold and not b.thrownAt and T >= (b.spec.throw or b.tear + 80) then
            b.thrownAt = T
            BRK.launch(b, b.lastHold)
        end
        if b.thrownAt then hold = nil end
    elseif b.tech == "rend" and b.gripW and not b.posed then
        -- upright: the engine's tail until the tear, then the stone one, flung from where it lay
        if b.torn and not b.thrownAt then
            hold = { at = b.gripW, cols = BRK_I }
            if T >= b.tear + 12 then b.thrownAt = T; BRK.launch(b, hold); hold = nil end
        end
    elseif b.tech == "heave" and b.tail then
        spec = BRK.stageHeave(b, T)
        if b.tube and b.torn then
            local st = BRK.heaveStone(b, T)
            if st then hold = { at = st.at, cols = st.cols, piv = st.piv } end
        end
    elseif (b.tech == "gnaw" or b.tech == "shard") and b.gripW and (b.swapped or not b.posed) then
        if b.tech == "gnaw" then spec, hold = BRK.stageGnaw(b, T) else spec, hold = BRK.stageShard(b, T) end
        -- upright (no poses): the engine's own tail until the tear, then the stone, parted
        if not b.posed and T < b.tear then hold = nil end
        if hold then b.lastHold = hold end
        if b.tech == "gnaw" and b.torn and not b.spatAt and T >= b.tear + b.spec.spit then b.spatAt = T; BRK.spit(b) end
        BRK.measure(b, T)
        if b.torn and not b.measLogged then b.measLogged = true; BRK.measureLog(b) end
    elseif b.tail and b.posed then
        spec = { frames = 4 }
    end
    if b.tail then b.junction = b.junction or { b.tail[1][1], b.tail[1][2], b.tail[1][3] } end
    b.hold = hold
    if spec and b.posed and not b.done then
        b.lastSpec = spec
        local ok, r, why = pcall(wum.render.wormPose, b.slot, spec)
        if ok and r ~= true and type(why) == "string" and string.sub(why, 1, 7) == "no clip" then
            spec.clips, spec.sliders = nil, nil
            ok, r, why = pcall(wum.render.wormPose, b.slot, spec)
        end
        if not (ok and r == true) and not b.poseWarned then
            b.poseWarned = true
            BRK.log("pose refused: %s", tostring(ok and why or r))
        end
        if not b.statusLogged and G.now - b.at > 2 and wum.render.wormPoseStatus then
            b.statusLogged = true
            local okS, st, n = pcall(wum.render.wormPoseStatus)
            BRK.log("wormPoseStatus %s (%s draws)", tostring(okS and st), tostring(n))
        end
    end
    -- the camera
    if b.cam and not b.done then
        local pose = BRK.camera(b, T)
        if pose then
            b.pose = pose
            if not BRK.apply(pose) then b.cam = false end
        end
    end
    -- the wipe out, then the end (the sim's "e" ends it on time; the end tick is the fallback)
    if T >= b.fin - BRK.K.WIPE then BRK.wipe = max(BRK.wipe, U.smooth((T - (b.fin - BRK.K.WIPE)) / 14)) end
    if T >= b.fin + 25 and not b.done then BRK.finish(b, "end tick") end
end

function BRK.drawWorld()
    -- mostly its own colours (a high ambient): under the old 0.5 the tail went grey-brown in any shade
    local lit = { lit = true, ambient = 0.8, cull = false }
    BRK.drawTrail()
    -- the stone tails are drawn untextured: their vertex colours carry the worm's skin under the crust
    for _, s in ipairs(BRK.stubs) do pcall(wum.draw.mesh, s.mesh, nil, s.m, 0xffffffff, lit) end
    local glass = {}
    for _, f in ipairs(BRK.flying) do
        f.m = BRK.model(f.m, f.cols[1], f.cols[2], f.cols[3], f.piv, f.at)
        if f.kind == "glass" then glass[#glass + 1] = f
        else pcall(wum.draw.mesh, f.mesh, nil, f.m, 0xffffffff, lit) end
    end
    local b = BRK.cur
    if b and b.tube and b.hold and not b.tube.thrown and not (b.done and b.tube.kept) then
        local h = b.hold
        local piv = h.piv or b.tube.grip
        local at = h.at
        if h.lift and h.lift > 0 then at = { at[1], at[2] + h.lift * 6, at[3] } end
        b.m = BRK.model(b.m, h.cols[1], h.cols[2], h.cols[3], piv, at)
        pcall(wum.draw.mesh, b.tube.mesh, nil, b.m, 0xffffffff, lit)
    end
    -- the see-through glass last (Shard's in the hand, then flung)
    if b and b.shardM and b.shard and b.shard.mesh then pcall(wum.draw.mesh, b.shard.mesh, nil, b.shardM, 0xffffffff, BRK.GLASS_OPTS) end
    for _, f in ipairs(glass) do pcall(wum.draw.mesh, f.mesh, nil, f.m, 0xffffffff, BRK.GLASS_OPTS) end
end

function BRK.drawHud()
    local W, H = G.sw, G.sh
    if BRK.letter > 0.01 then
        local bh = floor(H * 0.09 * U.smooth(BRK.letter))
        pcall(wum.draw.hudRect, 0, 0, W, bh, U.col(0x000000, 0.92), true)
        pcall(wum.draw.hudRect, 0, H - bh, W, H, U.col(0x000000, 0.92), true)
    end
    BRK.drawShardHud()
    if BRK.flash > 0.01 then pcall(wum.draw.hudRect, 0, 0, W, H, U.col(0xFFF3DA, 0.55 * BRK.flash), true) end
    BAN.wipe(BRK.wipe)
end

-- Shard: a glint where the hourglass sits and a streak from it to the glass as it leaves into the world (0.3 s).
function BRK.drawShardHud()
    local b = BRK.cur
    local S = b and b.shard
    if not (S and S.hud and b.shardAt and not b.done) then return end
    local u = (b.T - b.spec.fly[1]) / 15
    if u < 0 or u > 1 then return end
    local hx, hy = S.hud[1], S.hud[2]
    local a = 1 - U.smooth(u)
    local s = G.sh / 1080
    local r = (14 + 30 * U.outCubic(u)) * s
    pcall(wum.draw.hudLine, hx - r, hy, hx + r, hy, U.col(0xFFFFFF, a), 2.5 * s)
    pcall(wum.draw.hudLine, hx, hy - r, hx, hy + r, U.col(0xFFFFFF, a), 2.5 * s)
    pcall(wum.draw.hudLine, hx - r * 0.5, hy - r * 0.5, hx + r * 0.5, hy + r * 0.5, U.col(0xDDF2FF, a * 0.7), 1.5 * s)
    pcall(wum.draw.hudLine, hx - r * 0.5, hy + r * 0.5, hx + r * 0.5, hy - r * 0.5, U.col(0xDDF2FF, a * 0.7), 1.5 * s)
    if wum.render.worldToScreen then
        local at = b.shardAt
        local ok, sx, sy = pcall(wum.render.worldToScreen, { x = at[1], y = at[2], z = at[3] })
        if ok and type(sx) == "number" and type(sy) == "number" then
            pcall(wum.draw.hudLine, hx, hy, sx, sy, U.col(0xEAF7FF, 0.8 * a), 3 * s)
        end
    end
end

-- The hourglass steps aside while the show runs (HG.update).
function BRK.showing() return BRK.cur ~= nil or BRK.rel ~= nil end

-- A look check without the sim (lua.eval @sandtide SANDTIDE_BREAK(slot, "rend"|"heave")): the whole show on any worm,
-- timed from now as if the sim had sent the "s" line this tick. Nothing reaches the simulation; the stump and the stone
-- stay until the match ends (SANDTIDE_BREAK() clears them).
function SANDTIDE_BREAK(slot, tech)
    if slot == nil then
        for s in pairs(BRK.freed) do pcall(wum.render.wormStump, s, nil) end
        BRK.reset()
        return "cleared"
    end
    local w = G.byslot[math.tointeger(tonumber(slot) or -1) or -1]
    if not w then return "no worm" end
    local x, y, z = U.vx(w.pos)
    local t = BRK.TECH[tech or "rend"] and tech or "rend"
    local spec = ({ rend = { 330, 560 }, heave = { 300, 540 }, gnaw = { 360, 590 }, shard = { 380, 610 } })[t]
    BRK.testId = (BRK.testId or 900) + 1
    BRK.begin({ "s", tostring(BRK.testId), tostring(w.slot), t, tostring(G.tick), tostring(spec[1]), tostring(spec[2]),
        string.format("%.1f", x), string.format("%.1f", y), string.format("%.1f", z), string.format("%.3f", tonumber(w.yaw) or 0),
        tostring(w.health or 100) }, false)
    return string.format("break-out %s on slot %d (test id %d)", t, w.slot, BRK.testId)
end

-- SANDTIDE_BRKFX("sand" | "blood") forces the FX mode of the break-out (a look check without Bloodsand, or with it off);
-- SANDTIDE_BRKFX() lets Bloodsand decide again and reports the mode.
function SANDTIDE_BRKFX(mode)
    BRK.force = (mode == "sand" or mode == "blood") and mode or nil
    return string.format("fx %s (force=%s bloodsand on=%s tear=%s age=%.1f blood=%.1f)", BRK.gore() and "blood" or "sand",
        tostring(BRK.force), tostring(BRK.bs.on), tostring(BRK.bs.tear), G.now - BRK.bs.at, CFG.blood)
end

-- SANDTIDE_BRK() summarises the director's state; SANDTIDE_BONES(slot) tracks a worm and reports its tail and wrists
-- relative to its feet in its own frame (right, up, forward), for the measured constants above.
function SANDTIDE_BRK()
    local b = BRK.cur
    local tr = 0
    for i = 1, BRK.TR.N do if BRK.TR.ring[i] then tr = tr + 1 end end
    local fr = {}
    for s, f in pairs(BRK.freed) do
        fr[#fr + 1] = tostring(s) .. ":" .. tostring(BRK.stumpWhy[s]) .. (f.pool and string.format(":pool%.1f", f.pool.r) or "")
    end
    return string.format("cur=%s T=%.1f shot=%s torn=%s swapped=%s done=%s cam=%s rel=%s freed=%s stubs=%d flying=%d letter=%.2f wipe=%.2f planned=%s posed=%s trail=%d fx=%s loops=%s",
        b and (b.tech .. "#" .. b.id .. "@" .. b.slot) or "-", b and b.T or -1, b and tostring(b.shotName) or "-",
        tostring(b and b.torn), tostring(b and b.swapped), tostring(b and b.done), tostring(BRK.camSet), tostring(BRK.rel ~= nil),
        table.concat(fr, ","), #BRK.stubs, #BRK.flying, BRK.letter, BRK.wipe, tostring(b and b.planned), tostring(b and b.posed), tr, BRK.gore() and "blood" or "sand", tostring(AU.loops.trickle ~= nil))
end
function SANDTIDE_BONES(slot)
    slot = math.tointeger(tonumber(slot) or -1) or -1
    local w = G.byslot[slot]
    if not w then return "no worm" end
    pcall(wum.render.wormPose, slot, { frames = 30 })
    local ok, bones = pcall(wum.render.wormBones, slot)
    if not ok or type(bones) ~= "table" then return "no bones yet (tracking now; ask again)" end
    local fx, fy, fz = U.vx(bones.feet)
    local r, _, f = BRK.frame(tonumber(w.yaw) or 0)
    local out = {}
    for _, k in ipairs({ "main", "tailCut", "tail", "tail2", "tail3", "head", "neck", "shoulder_left", "wrist_left", "wrist_right" }) do
        local x, y, z = U.vx(bones[k])
        if x then
            local dx, dy, dz = x - fx, y - fy, z - fz
            out[#out + 1] = string.format("%s=(%.1f %.1f %.1f)", k, dx * r[1] + dz * r[3], dy, dx * f[1] + dz * f[3])
        end
    end
    return string.format("feet %.1f,%.1f,%.1f yaw %.2f: ", fx or 0, fy or 0, fz or 0, tonumber(w.yaw) or 0) .. table.concat(out, " ")
end

-------------------------------------------------------------------------------------------------------------- frame
local function resetMatch()
    L = { have = false }
    C, HOLD = nil, nil
    TM.reset()
    HN.arm, HN.lock, HN.waitId, HN.k = nil, nil, nil, 0
    HG.reset()
    LN.reset()
    CU.reset()
    DIR.reset()
    BRK.reset()
    BAN.big, BAN.cap = nil, nil
    AU.stopAll()
    for i = 1, PT.cap do PT.pool[i].on = false end
    PT.n = 0
    Petrify.reset()
end

local function update()
    local now = os.clock()
    G.dt = G.last and U.clamp(now - G.last, 0, 0.1) or 0
    G.last, G.now = now, now
    G.frame = G.frame + 1
    CFG.refresh()
    local ok, im = pcall(wum.game.inMatch)
    im = ok and im == true
    if not im then
        if G.inMatch then resetMatch() end
        G.inMatch = false
        Petrify.frame()
        return
    end
    G.inMatch = true
    local okt, tick = pcall(wum.game.tick)
    local prev = G.tick
    G.tick = okt and tonumber(tick) or 0
    -- A new match without a match end in between (the tick counts from each match's start).
    if G.tick + 100 < prev then resetMatch() end
    local okm, m = pcall(wum.game.match)
    G.m = okm and type(m) == "table" and m or nil
    local okw, w = pcall(wum.game.worms)
    G.w = okw and type(w) == "table" and w or nil
    local by = G.byslot
    for k in pairs(by) do by[k] = nil end
    if G.w then for _, x in ipairs(G.w) do if type(x) == "table" and x.slot then by[x.slot] = x end end end
    if wum.render.windowSize then
        local okz, ww, hh = pcall(wum.render.windowSize)
        if okz and type(ww) == "number" and type(hh) == "number" and hh > 0 then G.sw, G.sh = ww, hh end
    end
    local okc, cam = pcall(wum.render.camera)
    G.cam = okc and type(cam) == "table" and cam or nil
    if wum.render.gameCamera then
        local okg, gc = pcall(wum.render.gameCamera)
        G.gcam = okg and type(gc) == "table" and gc or G.cam
    else
        G.gcam = G.cam
    end
    HG.update()
    LN.update()
    PT.doom()
    PT.update()
    CU.update()
    Petrify.frame()
end

local updateG = U.guard("update", update)
local directorG = U.guard("director", function() DIR.update() end)
local breakoutG = U.guard("breakout", function() BRK.update() end)
wum.timers.every(0, function()
    pcall(AU.sweep)
    updateG()
    if G.inMatch then directorG(); breakoutG() end
end)

wum.draw.on("world", U.guard("draw.world", function()
    if not G.inMatch then return end
    CU.drawWorld()
    BRK.drawWorld()
end))
wum.draw.on("worldLate", U.guard("draw.worldLate", function()
    if not G.inMatch then return end
    LN.drawWorld()
    if wum.draw.sprite then PT.draw() end
end))
if wum.draw.hudImage and wum.draw.hudText then
    wum.draw.on("hud", U.guard("draw.hud", function()
        if not G.inMatch then return end
        BRK.drawHud()
        BAN.draw()
        HG.draw()
    end))
end

local function on(name, fn)
    local g = U.guard("event " .. name, fn)
    pcall(wum.events.on, name, function(p) g(p) end)
end
on("Sandtide.Line", MSG.line)
on("Sandtide.Curse", MSG.curse)
on("Sandtide.Clock", MSG.clock)
on("Sandtide.State", MSG.state)
on("Sandtide.Break", MSG.brk)
on("melange.turnHold", MSG.hold)
on("melange.turnHoldEnd", MSG.holdEnd)
on("Sandtide.Break", BRK.msg)
on("Sandtide.State", BRK.state)
on("mod.bloodsand.state", BRK.hearBloodsand)
on("melange.match.end", function() resetMatch() end)
Petrify.install()
-- A reload already stops this mod's voices (Melange does it); this only makes sure of it.
if wum.audio and wum.audio.stopAll then pcall(wum.audio.stopAll) end
TM.reset()
HG.reset()
LN.reset()
DIR.reset()

-- Debugging through lua.eval @sandtide: SANDTIDE_STATE() returns a one-line summary.
-- SANDTIDE_HUD() returns what the HUD shows: the shown team, every team's displayed ms, the flags and the sim's last clock.
function SANDTIDE_HUD()
    local d = {}
    for k = 0, 3 do d[#d + 1] = TM.c[k] and string.format("%.0f", TM.ms(k)) or "-" end
    return string.format("shown=%s active=%s disp=%s flags=%s state=%s remain=%.0f acc=%.0f tick=%s fill=%.2f hint=%s arm=%s flood=%s elapsed=%.0f",
        tostring(TM.shown), tostring(TM.active), table.concat(d, ","), tostring(TM.flags), tostring(HG.state),
        HG.remain or -1, TM.acc, tostring(TM.tick), HG.frac or -1, tostring(HN.slot()), tostring(HN.arm ~= nil),
        tostring(WG.flood), HG.elapsed or -1)
end
-- SANDTIDE_ARM(slot) opens the break-out armed window on a worm without the sim (a look check of the hint and the fan).
function SANDTIDE_ARM(slot)
    HN.arm = slot and { id = 0, slot = math.tointeger(tonumber(slot)), tick = G.tick, win = 200 } or nil
    return HN.arm and "armed" or "cleared"
end
function SANDTIDE_STATE()
    local n = 0
    local cw = {}
    local water = G.m and tonumber(G.m.waterLevel) or 0
    for slot, r in pairs(CU.w) do
        n = n + 1
        cw[#cw + 1] = string.format("%d:%.2f:%.1f%s", slot, r.dz or 0, r.y and (water - r.y) or -999, r.wash and "w" or "")
    end
    return "cw=" .. table.concat(cw, ",") .. " " .. string.format("water=%s line=%s phase=%s hg=%s remain=%s elapsed=%s curse=%s hold=%s dir=%s/%s T=%.0f cam=%s cursed=%d parts=%d segs=%d sheet=%s ribbon=%s tick=%s intro=%.2f rel=%s wash=%s",
        tostring(G.m and G.m.waterLevel), tostring(L.line), tostring(L.phase), tostring(HG.state), tostring(HG.remain), tostring(HG.elapsed),
        C and (C.status .. "@" .. C.tick) or "-", HOLD and (HOLD.ticks .. "@" .. HOLD.tick) or "-",
        tostring(DIR.active), tostring(DIR.mode), DIR.T or 0, tostring(DIR.cam), n, PT.n, LN.ns or 0,
        tostring(LN.sheet), tostring(LN.ribbon), tostring(G.tick), HG.introK or 0, tostring(DIR.rel ~= nil), tostring(DIR.wash ~= nil))
end

-- SANDTIDE_GROUPS() lists the game's active input groups; SANDTIDE_PETRIFY(slot, level[, dissolve]) casts any worm (a
-- look check without waiting for the curse; 0 clears it).
function SANDTIDE_GROUPS()
    if not (wum.input and wum.input.groups) then return "no wum.input.groups" end
    local ok, g = pcall(wum.input.groups)
    if not ok or type(g) ~= "table" then return "groups: " .. tostring(g) end
    return table.concat(g, ",")
end
function SANDTIDE_LINEPOINT(i)
    i = math.floor(tonumber(i) or 0)
    if not (LN.ns and i >= 0 and i < LN.ns) then return nil end
    return LN.segs[i * 4 + 1], L.line, LN.segs[i * 4 + 2]
end
function SANDTIDE_PETRIFY(slot, level, dissolve)
    Petrify.resend()
    return Petrify.setWorm(slot, level, slot, dissolve)
end
-- SANDTIDE_SHOT(slot) picks and logs the tour's camera stop for any worm (no camera move). SANDTIDE_TOUR("1,2,3")
-- plays the whole curse show on those worms without a sim curse (the camera tour, the casts, the mounds), timed by
-- the wall clock; SANDTIDE_TOUR("") clears it. Both are look checks: nothing reaches the simulation.
function SANDTIDE_SHOT(slot)
    local w = G.byslot[math.tointeger(tonumber(slot) or -1) or -1]
    if not w then return "no worm" end
    local x, y, z = U.vx(w.pos)
    local s = DIR.shot({ slot = w.slot, x = x, y = y, z = z, yaw = tonumber(w.yaw) or 0, name = w.name })
    if not s then return "no shot" end
    return string.format("off %d h %d d %d sight %.2f worms %.2f swing %d d0 %.1f rays %d", s.off, s.h, s.d, s.vis, s.pen,
        s.side, s.d0, DIR.rays)
end
-- SANDTIDE_STRIKE() replays the hourglass's strike beat (look check, HUD only). SANDTIDE_WASH(slot) plays the wash
-- (the burst, the floating grains and the wash shot) on a worm cursed by SANDTIDE_TOUR or the sim (look check).
function SANDTIDE_STRIKE()
    if not L.have then return "no line yet" end
    HG.strike(true, HG.team, false)
    return "strike beat"
end
function SANDTIDE_WASH(slot)
    local rec = CU.w[math.tointeger(tonumber(slot) or -1) or -1]
    if not rec then return "not cursed" end
    local water = G.m and tonumber(G.m.waterLevel) or rec.y
    rec.final, rec.wash = true, G.now
    PT.wash(rec, max(water, rec.y + 4), 1)
    AU.play("sand_grind", 0.85, 0.72)
    return "wash " .. tostring(DIR.washStart(rec))
end
function SANDTIDE_TOUR(csv)
    local slots = {}
    for _, s in ipairs(U.split(tostring(csv or ""), ",")) do
        local n = math.tointeger(tonumber(s))
        if n and n >= 0 and n < GSLOTS() then slots[#slots + 1] = n end
    end
    if #slots == 0 then
        DIR.reset(); CU.reset(); C = nil
        return "cleared"
    end
    local c = { slots = slots, holdTicks = 60 + #slots * 175 + 50, tick = G.tick, intro = 60, per = 175, outro = 50,
                status = "ok", at = G.now, test = true }
    C = c
    CU.reset()
    CU.begin(c, true)
    DIR.start(c, nil, "tour")
    return string.format("tour of %d worms, %d ticks", #slots, c.holdTicks)
end

U.log("sandtide " .. tostring(wum.mod and wum.mod.version) .. " client loaded")
