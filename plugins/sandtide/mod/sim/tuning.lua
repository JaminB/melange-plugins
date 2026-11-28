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
