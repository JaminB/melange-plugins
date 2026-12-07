-- Foldspace, the sim side (Lua 5.0, the match VM). It changes nothing in a match: it publishes what the map scripts say
-- as notes for computer players (Melange 0.21; an older Melange has no notes and this does nothing).

-- Caldera's mine factory (sim/caldera.lua) -> the note foldspace.mines: {turn, next, volleys, sure}. `next` is the next
-- turn whose start can bring a volley; `sure` is false once the island may hold its full count of mines.
wum.events.on("Foldspace.Mines", function(name, text)
    if not wum.sim.note then return end
    local _, _, turn, next, volleys, sure = string.find(tostring(text), "^(%d+),(%d+),(%d+),(%d)$")
    if not turn then return end
    local ok, why = wum.sim.note("mines", { turn = tonumber(turn), next = tonumber(next), volleys = tonumber(volleys),
        sure = sure == "1" })
    if not ok then wum.log.warn("foldspace: the mines note was refused:", why) end
end)
