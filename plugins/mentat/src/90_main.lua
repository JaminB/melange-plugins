-- main: load the tables, then look for the catalogue once a second until the registry has it (it is built after the
-- mods have loaded).
do
  local TRIES = 30

  local function refuse(what, problems)
    for i = 1, math.min(#problems, 5) do U.log("error", what, problems[i]) end
  end

  local okL, pl = LEVELS.load(LEVELS_DATA)
  if not okL then refuse("levels.lua:", pl) end
  local okP, pp = PERSONAS.load(PERSONAS_DATA)
  if not okP then refuse("personas.lua:", pp) end
  MAIN.ready = okL and okP
  MAIN.tries = 0

  local function look()
    if MAIN.catalog or MAIN.tries >= TRIES then return end
    MAIN.tries = MAIN.tries + 1
    local c, teams = CATALOG.find()
    if c then
      MAIN.catalog = c
      refuse("catalogue:", CATALOG.check(c))
      U.log("info", string.format("%s: catalogue in the registry, %d levels, %d personas; AI teams %s, up to %d teams",
        tostring(c.version), #c.levels, #c.personas, teams.aiReady and "ready" or "not available in this Melange",
        teams.maxTeams or 4))
    elseif MAIN.tries >= TRIES then
      U.log("warn", "no catalogue in the rules registry")
    else
      wum.timers.after(1, MAIN.look)
    end
  end
  MAIN.look = U.guard("catalogue", look)
  wum.timers.after(1, MAIN.look)
end
