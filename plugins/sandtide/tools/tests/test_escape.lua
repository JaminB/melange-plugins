-- Sandtide's break-out rules (mod/sim/main.lua), run against a stub of the sim API with Lua 5.4:
--   lua54_cli test_escape.lua   (from the plugin folder; run_tests.py does this)
-- The sim is Lua 5.0 code: this loads it with its two 5.0-only spellings rewritten (unpack(arg), table.getn).
local SRC = os.getenv("SANDTIDE_SIM") or "mod/sim/main.lua"
local f = assert(io.open(SRC, "rb"))
local code = f:read("a"):gsub("\r\n", "\n")
f:close()
code = code:gsub("unpack%(arg%)", "table.unpack({...})")
table.getn = table.getn or function(t) return #t end

local fails, total = 0, 0
local function check(name, cond)
    total = total + 1
    if not cond then fails = fails + 1; print("FAIL " .. name) end
end

-- One match: returns the env with the driver functions. clockFrozen is flipped by a "weapon use".
local function newGame(opts)
    opts = opts or {}
    local E = { tick = 0, timers = {}, handlers = {}, sent = {}, logs = {}, ended = 0, frozen = false, left = 20000 }
    local storage = {}
    local data = { ActiveWormIndex = 3, CurrentTeamIndex = 0, TurnTimeRemaining = 20000, RoundTime = 1800000 }
    local worm = {
        alive = function() return true end, anchored = function() return true end, state = function() return 0 end,
        team = function() return 0 end, aim = function() return 0.15 end, health = function() return 100 end,
        pos = function() return 0, 0, 0 end, yaw = function() return 0 end,
        anchor = function() return true end, moveScale = function() return 1, 1 end,
        damage = function(_, n) return 100 - n end,
    }
    local function sched(n, fn, every)
        local h = { at = E.tick + n, fn = fn, every = every and n or nil }
        E.timers[#E.timers + 1] = h
        return h
    end
    local wum = {
        mod = { version = "test" },
        log = {
            info = function(...) E.logs[#E.logs + 1] = table.concat({ ... }, " ") end,
            warn = function(...) E.logs[#E.logs + 1] = "WARN " .. table.concat({ ... }, " ") end,
        },
        events = { on = function(name, fn)
            E.handlers[name] = E.handlers[name] or {}
            table.insert(E.handlers[name], fn)
            return #E.handlers[name]
        end },
        sim = {
            storage = storage, tick = function() return E.tick end,
            scheme = function() return "FETXT.Scheme.Sandworms" end,
            rulesHash = function() return nil end,
            getData = function(id) return data[id] end,
            sendString = function(name, v) E.sent[#E.sent + 1] = name .. ":" .. v; return true end,
            every = function(n, fn) return sched(n, fn, true) end,
            after = function(n, fn) return sched(n, fn, false) end,
            cancel = function(h) if h then h.dead = true end end,
            worm = function() return worm end, worms = function() return { 0, 1, 2, 3 }, 4 end,
            slots = function() return 16 end, random = function() return 1 end,
            land = function() return 0, 0, 0, 100, 100, 100 end,
            turnHold = function() return 0, 0 end, holdTurn = function() return true end,
            releaseTurn = function() return true end,
            endTurn = function() E.ended = E.ended + 1; return true end,
        },
    }
    E.data, E.storage, E.wum = data, storage, wum
    _G.wum = wum
    assert(load(code, "=sim", "t"))()
    storage.cursed = { 3 }      -- the sim resets its state at load; worm 3 is cursed
    storage.cursedBy = { [0] = 1 }
    function E.fire(name, ...)
        for _, fn in ipairs(E.handlers[name] or {}) do fn(name, ...) end
    end
    function E.step(n)
        for _ = 1, n do
            E.tick = E.tick + 1
            if not E.frozen then E.left = E.left - 20; data.TurnTimeRemaining = E.left end
            local list = {}
            for _, h in ipairs(E.timers) do list[#list + 1] = h end
            for _, h in ipairs(list) do
                if not h.dead and E.tick >= h.at then
                    if h.every then h.at = E.tick + h.every else h.dead = true end
                    h.fn()
                end
            end
        end
    end
    function E.press(input) E.fire("sim.anchorInput", 3, input, E.tick) end
    function E.count(pat)
        local n = 0
        for _, l in ipairs(E.logs) do if l:find(pat) then n = n + 1 end end
        return n
    end
    function E.sentKind(k)
        local n = 0
        for _, l in ipairs(E.sent) do if l:find("^Sandtide.Break:" .. k .. ",") then n = n + 1 end end
        return n
    end
    -- A turn of worm 3 in play: the clock has been running for a second.
    E.fire("sim.turnStarted")
    if opts.startSel then E.fire("Weapon.Selected") end
    E.step(60)
    return E
end

-- 1. An empty click launches nothing: it does not lock the turn, the escape still works.
do
    local E = newGame()
    E.press("fire")
    E.step(20)
    check("empty click: not fired", E.count("break fired") == 0)
    check("empty click: no lock message", E.sentKind("f") == 0)
    E.press("jump"); E.step(30); E.press("jump"); E.step(2)
    check("empty click: the escape starts", E.ended == 1 and E.count("break s tick") == 1)
end

-- 1b. Accepting a worm in Worm Select by click while a window is open does not lock or close it either.
do
    local E = newGame()
    E.press("jump"); E.step(5)
    E.press("fire"); E.step(20)
    check("click with a window: window stays", E.count("why=fired") == 0)
    E.step(5); E.press("jump"); E.step(2)
    check("click with a window: escape starts", E.ended == 1)
end

-- 2. A press that stops the turn clock is a weapon use: refused, the hint is told.
do
    local E = newGame()
    E.press("fire"); E.frozen = true
    E.step(20)
    check("real shot: locked, clients told", E.sentKind("f") == 1 and E.count("break fired") == 1)
    E.press("jump"); E.step(30); E.press("jump"); E.step(2)
    check("real shot: no escape", E.ended == 0 and E.count("why=fired") >= 1)
end

-- 2b. A JUMP right after a fire press waits for the verdict (no escape in the gap).
do
    local E = newGame()
    E.press("jump"); E.step(30)
    E.press("fire"); E.frozen = true; E.step(3)
    E.press("jump"); E.step(2)
    check("jump inside the verdict: no escape", E.ended == 0)
    E.step(20)
    check("jump inside the verdict: window closed by the lock", E.count("why=fired") == 1)
end

-- 2c. The Shotgun's first shot leaves the clock running and says nothing until its second shot: a weapon picked this
-- turn (Weapon.Selected after the turn start) makes the press a weapon use. The turn's own default-weapon message
-- (within 5 ticks of the turn start) is not a pick.
do
    local E = newGame()
    E.fire("Weapon.Selected")
    E.press("fire")
    E.step(25)
    check("pick + press, clock running: locked", E.sentKind("f") == 1 and E.count("break fired") == 1)
    E.press("jump"); E.step(30); E.press("jump"); E.step(2)
    check("pick + press: no escape", E.ended == 0)
    local F = newGame({ startSel = true })
    F.press("fire"); F.step(25)
    check("default weapon message only: an empty click locks nothing", F.sentKind("f") == 0)
end

-- 2d. A JUMP that comes while a fire press is being judged is not lost when the press launched nothing.
do
    local E = newGame()
    E.press("fire"); E.step(3)
    E.press("jump"); E.step(25)
    check("jump during the verdict: window opens afterwards", E.count("break a ") == 1 and E.sentKind("f") == 0)
    E.step(5); E.press("jump"); E.step(2)
    check("jump during the verdict: second jump escapes", E.ended == 1)
end

-- 3. Weapon.Fired (the Shotgun's second shot, say) locks too.
do
    local E = newGame()
    E.fire("Weapon.Fired")
    check("Weapon.Fired locks", E.sentKind("f") == 1)
    E.press("jump"); E.step(30); E.press("jump"); E.step(2)
    check("Weapon.Fired: no escape", E.ended == 0)
    E.fire("sim.turnStarted"); E.step(60)
    E.press("jump"); E.step(30); E.press("jump"); E.step(2)
    check("lock ends with the turn", E.ended == 1)
end

-- 4. A second JUMP before 0.5 s is answered with "w" and the window stays; a later one confirms.
do
    local E = newGame()
    E.press("jump"); E.step(13)
    E.press("jump")
    check("early jump: wait message", E.sentKind("w") == 1 and E.ended == 0)
    check("early jump: window open", E.count("break c ") == 0)
    E.step(15)
    E.press("jump"); E.step(2)
    check("jump after 0.5 s confirms", E.ended == 1)
end

print(string.format("%d/%d checks passed", total - fails, total))
os.exit(fails == 0 and 0 or 1)
