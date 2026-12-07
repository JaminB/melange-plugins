-- Caldera's level script (Lua 5.0, the match VM): when the crater's mine factory can throw its next volley.
-- It only counts turns and posts Foldspace.Mines; sim/main.lua turns that into the note foldspace.mines (a level script's
-- own notes would be filed under "foldspace:caldera"). It never touches the factory, the mines or a random number.
--
-- The engine's factory counts its idle turns down at every turn start. At 0 it throws, when fewer mines than its target
-- lie in the level, and starts counting again. The script cannot see the throw itself, so it takes every check for one:
-- exact while the volleys so far cannot have filled the level to the target, a guess after that ("sure" in the note).
local IDLE, VOLLEY, TARGET = 3, 4, 24   -- maps/caldera/caldera.ergpatch.json: inactiveTurns, throw.volley, activation

local S = wum.sim.storage
S.left, S.volleys = IDLE, 0

wum.events.on("sim.turnStarted", function(name, turn)
    S.left = S.left - 1
    if S.left <= 0 then
        S.left = IDLE
        S.volleys = S.volleys + 1
    end
    local sure = 0
    if S.volleys * VOLLEY < TARGET then sure = 1 end
    -- turn, the next turn that can bring a volley, the volleys so far, whether that is sure
    local ok, why = wum.sim.sendString("Foldspace.Mines", string.format("%d,%d,%d,%d", turn, turn + S.left, S.volleys, sure))
    if not ok then wum.log.warn("foldspace: Foldspace.Mines not sent:", why) end
end)
