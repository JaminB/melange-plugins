-- Mentat's play styles, keyed by the persona ids of spice.json's aiCatalog (which holds the labels, names, voice and
-- looks; core's aiCatalog has no room for a style). Plain data: tools/build_lua.py copies this file into
-- client/init.lua, so run it after an edit. src/30_personas.lua holds the format.
--
-- Every value is 0..1, 0.5 being "as the level plays". A style changes which good plan is chosen, never the level's
-- aim error, pacing or movement rules. "random" has no style: the host resolves it to a real persona when it approves
-- the team. "neutral" is test-only: the level table with no persona terms.
return {
  sardaukar = {aggression = 0.95, caution = 0.1, patience = 0.2, melee = 0.8, novelty = 0.4, cruelty = 0.6,
    showmanship = 0.4, loyalty = 0.6, greed = 0.2, vengeance = 0.6},
  tactician = {aggression = 0.5, caution = 0.7, patience = 0.7, melee = 0.15, novelty = 0.4, cruelty = 0.3,
    showmanship = 0.1, loyalty = 0.8, greed = 0.5, vengeance = 0.1},
  fremen = {aggression = 0.5, caution = 0.6, patience = 0.95, melee = 0.5, novelty = 0.6, cruelty = 0.4,
    showmanship = 0.2, loyalty = 0.9, greed = 0.3, vengeance = 0.6},
  reaver = {aggression = 0.8, caution = 0.2, patience = 0.3, melee = 0.5, novelty = 0.5, cruelty = 1.0,
    showmanship = 0.8, loyalty = 0.0, greed = 0.4, vengeance = 0.8},
  ["bene-gesserit"] = {aggression = 0.3, caution = 0.95, patience = 0.8, melee = 0.2, novelty = 0.5, cruelty = 0.4,
    showmanship = 0.4, loyalty = 0.6, greed = 0.5, vengeance = 0.3},
  swordmaster = {aggression = 0.8, caution = 0.35, patience = 0.4, melee = 1.0, novelty = 0.4, cruelty = 0.5,
    showmanship = 0.7, loyalty = 0.8, greed = 0.2, vengeance = 0.5},
  smuggler = {aggression = 0.4, caution = 0.5, patience = 0.4, melee = 0.3, novelty = 1.0, cruelty = 0.3,
    showmanship = 0.6, loyalty = 0.4, greed = 1.0, vengeance = 0.3},
  navigator = {aggression = 0.5, caution = 0.8, patience = 0.9, melee = 0.0, novelty = 0.5, cruelty = 0.4,
    showmanship = 0.3, loyalty = 0.6, greed = 0.05, vengeance = 0.2},
}
