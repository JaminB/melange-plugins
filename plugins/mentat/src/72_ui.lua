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
    local p = UI.personaText(t.persona)
    return "MENTAT " .. UI.levelText(t.level) .. (p and (" " .. p) or "")
  end

  -- The line the machine that plays a team shows, or nil: it is the machine's own, never the others'.
  function UI.notice(turn, exec, teams)
    if not (turn and turn.pilot and turn.team) then return nil end
    local name
    for _, t in ipairs(teams) do if t.slot == turn.team then name = t.name end end
    name = name or "Your computer team"
    local lock = "Your keys and weapon panel are locked while " .. name .. " plays"
    if turn.fallback then return name .. " is on autopilot", lock end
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
    local size = 11 * s
    -- the badges: left of the bar column, one row each, in the alliance's colour; "autopilot" next to its badge
    for i, t in ipairs(teams) do
      local y = (TOP - 22) * s - (#teams - i + 1) * (size * 1.7) + 0
      local x = W - (BAR_RIGHT + BAR_W + 6) * s
      local w = chip(x, y, size * 1.5, UI.badge(t), size, (COLOUR[(t.alliance & 3) + 1] or COLOUR[1]) | 0xE0, 0xFFFFFFFF)
      if FB[t.slot] then chip(x - w - 4 * s, y, size * 1.5, "AUTOPILOT", size, 0x202020E0, 0xFFC040FF) end
    end
    -- the owner's notice
    local turn = wum.game.turn()
    local a, b = UI.notice(turn, EXEC.current and EXEC.current(), teams)
    if a then
      local big = math.max(16, H / 34)
      wum.draw.hudText(W / 2, H * 0.17, a, 0xFFF6DFFF, big, {align = "center", shadow = 0x000000C0})
      wum.draw.hudText(W / 2, H * 0.17 + big * 1.3, b, 0xFFD070FF, big * 0.7, {align = "center", shadow = 0x000000C0})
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
