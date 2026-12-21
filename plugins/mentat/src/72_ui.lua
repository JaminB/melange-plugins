-- UI: what a player sees of the computer teams (DESIGN 3.15): a Mentat badge for each computer team beside the team bars; an
-- "autopilot" marker, on every machine, for a team the game's own AI plays; and, on the machine that plays a team only,
-- "<name> is thinking..." and a notice that its keys are locked. All of it is drawn, never sent: nothing here touches the sim.
do
  local FB = {}                  -- team -> true while the game's own AI plays it (set by the team's last turn)
  local BAR_RIGHT, BAR_W, ROW = 56, 118, 26      -- the engine's bar column at 720 rows high (t8_hud_logic.h)
  local TOP = 252                                 -- the first bar's row, at 720 rows high
  local COLOUR = {0xD83A3A00, 0x2E80D800, 0x3CAE3C00, 0xE6C82800}   -- the alliances' colours: red, blue, green, yellow

  -- Computer teams: slot -> {name, alliance, level, persona}, in slot order.
  function UI.teams()
    local notes, out = wum.game.notes("mentat") or {}, {}
    for _, t in ipairs(wum.game.teams() or {}) do
      local n = notes["team." .. t.slot]
      if t.ai and n then
        out[#out + 1] = {slot = t.slot, name = t.name, alliance = t.alliance or t.slot, level = n.level, persona = n.persona}
      end
    end
    table.sort(out, function(a, b) return a.slot < b.slot end)
    return out
  end

  local function label(list, key, id)
    for _, e in ipairs(MAIN.catalog and MAIN.catalog[list] or {}) do
      if e[key] == id then return e.label end
    end
  end
  function UI.levelText(level) return label("levels", "level", level) or (level == 6 and "God" or "CPU " .. tostring(level)) end
  function UI.personaText(id)
    if not id or id == "neutral" or id == "random" then return nil end
    return label("personas", "id", id) or id
  end
  function UI.badge(t)
    if t.persona == "companion" then return "Phone" end   -- a person plays it: its level only stands in for them
    local p = UI.personaText(t.persona)
    return "MENTAT " .. UI.levelText(t.level) .. (p and (" " .. p) or "")
  end

  -- "choosing a plan", "solving the puzzle, 0:34", "Level 5!", "Below zero!" or "out of time, level 1" for a phone team's stage
  -- (see REMOTE.stage).
  function UI.stageText(st)
    if st.stage == "level" then
      if st.answered == false then return "out of time, level " .. tostring(st.level) end
      if st.level == 0 then return "Below zero!" end
      return "Level " .. tostring(st.level) .. "!"
    elseif st.stage == "puzzle" then
      local secs = math.max(0, math.ceil((st.msLeft or 0) / 1000))
      return string.format("solving the puzzle, %d:%02d", secs // 60, secs % 60)
    end
    return "choosing a plan"
  end

  -- The line the machine that plays a team shows, or nil: it is the machine's own, never the others'.
  function UI.notice(turn, exec, teams)
    if not (turn and turn.pilot and turn.team) then return nil end
    local name
    for _, t in ipairs(teams) do if t.slot == turn.team then name = t.name end end
    name = name or "Your computer team"
    local lock = "Your keys and weapon panel are locked while " .. name .. " plays"
    if turn.fallback then return name .. " is on autopilot", lock end
    -- a phone's turn: its stage and its level, nothing of the plan itself
    local st = REMOTE and REMOTE.stage and REMOTE.stage(turn.team)
    if st then return name .. ": " .. UI.stageText(st), lock end
    if exec and exec.team == turn.team and exec.started then return name .. " is playing", lock end
    return name .. " is thinking...", lock
  end

  local function fill(x0, y0, x1, y1, rgba) wum.draw.hudRects({x0, y0, x1, y1}, rgba) end

  local function chip(x, y, h, text, size, bg, fg)
    local w = wum.draw.textSize(text, size) + h * 0.8
    fill(x - w, y, x, y + h, bg)
    wum.draw.hudText(x - w / 2, y + (h - size) / 2 - 1, text, fg, size, {align = "center", shadow = false})
    return w
  end

  function UI.draw()
    local teams = UI.teams()
    if #teams == 0 then return end
    local W, H = wum.render.windowSize()
    local s = math.max(0.5, H / 720)
    local size, row = 14 * s, 22 * s
    -- the badges: a column under the team bars (and under Melange's own for teams 5 to 8), right edge on theirs, one row each,
    -- in the alliance's colour; "AUTOPILOT" to the left of its badge
    local right = W - BAR_RIGHT * s
    local top = (TOP + (#(wum.game.teams() or {}) > 4 and 4 * ROW + 10 or 0)) * s
    for i, t in ipairs(teams) do
      local y = top + (i - 1) * (row + 3 * s)
      local text = t.name .. "  " .. UI.badge(t)
      local w = chip(right, y, row, text, size, (COLOUR[(t.alliance & 3) + 1] or COLOUR[1]) | 0xD8, 0xFFFFFFFF)
      if FB[t.slot] then chip(right - w - 4 * s, y, row, "AUTOPILOT", size, 0x202020E0, 0xFFC040FF) end
    end
    -- the owner's notice
    local turn = wum.game.turn()
    local a, b = UI.notice(turn, EXEC.current and EXEC.current(), teams)
    if a then
      local big = math.max(16, H / 34)
      local wa, wb = wum.draw.textSize(a, big), wum.draw.textSize(b, big * 0.7)
      local half = math.max(wa, wb) / 2 + big
      fill(W / 2 - half, H * 0.28 - big * 0.4, W / 2 + half, H * 0.28 + big * 2.6, 0x000000A0)
      wum.draw.hudText(W / 2, H * 0.28, a, 0xFFF6DFFF, big, {align = "center", shadow = 0x000000C0})
      wum.draw.hudText(W / 2, H * 0.28 + big * 1.3, b, 0xFFD070FF, big * 0.7, {align = "center", shadow = 0x000000C0})
      if not UI.shown then
        UI.shown = true
        U.log("info", "ui: notice: " .. a .. " | " .. b)
      end
    else
      UI.shown = nil
    end
  end

  U.on("melange.turn", function(e)
    if e.ai and e.team then
      local was = FB[e.team]
      FB[e.team] = e.fallback and true or nil
      if (was or false) ~= (FB[e.team] or false) then
        U.log("info", string.format("ui: team %d autopilot %s", e.team, FB[e.team] and "on" or "off"))
      end
    end
  end)
  local function reset() FB, UI.shown = {}, nil end
  U.on("melange.match.start", reset)
  U.on("melange.match.end", reset)
  UI.fallback = function() return FB end
  if wum.draw and wum.draw.on then wum.draw.on("hud", U.guard("ui", UI.draw)) end
end
