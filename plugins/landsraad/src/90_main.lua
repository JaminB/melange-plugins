-- main: the "screen" draw callback that runs every surface (the lobby pill, the panel, the match card, the toasts and
-- the popovers) each under its own guard, the open hotkey, the keys of the open panel and the keyboard focus. While the
-- panel is open it holds wum.input.focus(true), so keys never reach the frontend menus underneath; Esc closes it. In a
-- match the hotkey opens the compact read-only card instead, which takes no focus and no mouse.
do
  local C = SKIN.C
  local TOAST_MS, MAX_TOASTS = 3000, 3

  local function focusOn()
    if not W.focused() then pcall(wum.input.focus, true) end
  end

  local function focusOff()
    W.blur()
    pcall(wum.input.focus, false)
  end

  ---------------------------------------------------------------- toasts

  local toasts = {}            -- {id, text, kind, at, life, actions = {{label, fn}}}

  local function toast(t)
    t.at = U.now()
    t.text = U.trim(t.text, 160)
    -- one log line per toast: the session log says what the player was told and when
    U.log("info", "toast", t.id or "-", t.text)
    for i, o in ipairs(toasts) do
      if (t.id and o.id == t.id) or (not t.id and o.text == t.text) then
        toasts[i] = t
        return t
      end
    end
    toasts[#toasts + 1] = t
    while #toasts > 6 do table.remove(toasts, 1) end
    return t
  end

  function MAIN.toast(text, kind, ms)
    return toast{text = text, kind = kind or "info", life = ms or TOAST_MS}
  end
  function MAIN.toasts() return toasts end

  U.on("toast", function(t) toast(t) end)

  local function drawToasts()
    local now = U.now()
    for i = #toasts, 1, -1 do
      local t = toasts[i]
      if now - t.at >= (t.life or TOAST_MS) then table.remove(toasts, i) end
    end
    local s = SKIN.s
    local ww = select(1, wum.render.windowSize())
    -- below the core's own notices at the top of the window: both tell of the host's change at the same moment
    local y = 78 * s
    local h, size = 46 * s, 17 * s
    if SHELL.isOpen() then
      -- never over the open panel: under it (or on the window's bottom edge when the panel leaves no room)
      local _, wh = wum.render.windowSize()
      local _, _, _, py1 = SHELL.rect(s)
      y = math.min(py1 + 10 * s, wh - h - 4 * s)
    end
    for i = 1, math.min(#toasts, MAX_TOASTS) do
      local t = toasts[i]
      local left = (t.life or TOAST_MS) - (now - t.at)
      local base = SKIN.alpha
      SKIN.alpha = base * U.clamp(left / 300, 0, 1) * U.clamp((now - t.at) / 150, 0, 1)
      -- a new toast drops in from above (and the ones under it follow)
      local drop = 1 - SHELL.fx.ease(t.at, 220)
      if drop > 0 then y = y - drop * 18 * s end
      -- (the measure is cached at half-pixel sizes: a little room keeps a long text from being cut by a pixel)
      local tw = math.min(SKIN.measure(t.text, size, "display") * 1.02 + 2 * s, ww * 0.7)
      local bws, bw = {}, 0
      for j, act in ipairs(t.actions or {}) do
        bws[j] = SKIN.measure(act[1], 15 * s, "display") + 36 * s
        bw = bw + bws[j] + 8 * s
      end
      local w = tw + bw + 40 * s
      local x0 = (ww - w) / 2
      W.active = t.actions ~= nil and left > 300
      if t.actions then W.region("main.toast." .. i, x0, y, x0 + w, y + h, "arrow") end
      SKIN.nine("tooltip", x0, y, x0 + w, y + h)
      SKIN.text(x0 + 18 * s, y, t.text, size, t.kind == "error" and C.error or C.cream,
        {kind = "display", vcenter = h, maxWidth = tw + 1})
      local x = x0 + 18 * s + tw + 12 * s
      for j, act in ipairs(t.actions or {}) do
        if W.button("main.toast." .. i .. "." .. j, x, y + 6 * s, x + bws[j], y + h - 6 * s, act[1], {size = 15 * s}) then
          for k, o in ipairs(toasts) do if o == t then table.remove(toasts, k) break end end
          local ok, err = pcall(act[2])
          if not ok then U.log("error", "toast action", err) end
        end
        x = x + bws[j] + 8 * s
      end
      SKIN.alpha = base
      y = y + h + 8 * s
    end
    W.active = true
  end

  ---------------------------------------------------------------- hotkey, focus, keys

  U.on("hotkey", function(name)
    if name ~= "open" then return end
    if LOBBY.inMatch() then
      if SHELL.isOpen() then SHELL.setOpen(false) else SHELL.toggleCard() end
    else
      SHELL.setCard(false)
      SHELL.toggle()
    end
  end)

  U.on("shell.open", function(open)
    if open then
      focusOn()
      -- the open panel tells what the host changed: its toast has done its work
      for i = #toasts, 1, -1 do
        if toasts[i].id == "host-changed" then table.remove(toasts, i) end
      end
    else
      W.closePopover()
      focusOff()
    end
  end)

  -- Bare F-key hotkeys do not fire while a mod has the focus, so the open key closes the panel here. A key with
  -- Ctrl, Shift or Alt still reaches the hotkey itself.
  local function bare(key) return type(key) == "string" and not key:find("+", 1, true) and key or nil end

  wum.events.on("melange.input.key", U.guard("main.key", function(p)
    if not SHELL.isOpen() or p.down == false then return end
    local key = type(p.key) == "string" and p.key:upper() or ""
    if SHELL.modal() then
      if key == "ESCAPE" or key == "ESC" then SHELL.answerModal("cancel")
      elseif (key == "RETURN" or key == "ENTER") and not p["repeat"] then SHELL.answerModal("keep") end
      return
    end
    if SHELL.tabKey(key, p) then return end
    if key == "ESCAPE" or key == "ESC" then
      -- Esc first ends a focused text box (the widgets handle it) or a popover; otherwise it closes the panel
      if W.popoverOpen() then W.closePopover()
      elseif not W.focused() then SHELL.setOpen(false) end
    elseif p.ctrl and key == "F" and not p["repeat"] then
      SHELL.focusSearch()
    elseif p.ctrl and key == "TAB" then
      SHELL.cycleTab(p.shift and -1 or 1)
    elseif p.ctrl and not W.focused() and (key == "Z" or key == "Y") and not p["repeat"] then
      if key == "Z" and not p.shift then ST.undo() else ST.redo() end
    elseif not p.ctrl and not p.alt and not p.shift and not p["repeat"] and bare(CFG.hotkeyKey()) == key then
      SHELL.setOpen(false)
    end
  end))

  ---------------------------------------------------------------- the frame

  local pieces = {
    {"draw.pill", function() LOBBY.drawPill() end},
    {"draw.shell", function() SHELL.draw() end},
    {"draw.card", function() SHELL.drawCard() end},
    {"draw.toasts", drawToasts},
    {"draw.popover", function() W.drawPopover() end},
  }
  for _, p in ipairs(pieces) do p[2] = U.guard(p[1], p[2]) end

  function MAIN.draw()
    SKIN.ensure()
    SKIN.s = SHELL.scale()
    SHELL.fx.tick()
    W.beginFrame()
    -- a match began under the open panel: it has no use there
    if SHELL.isOpen() and LOBBY.inMatch() then SHELL.setOpen(false) end
    for _, p in ipairs(pieces) do
      SKIN.alpha, W.active = 1, true
      p[2]()
    end
    SKIN.alpha, W.active = 1, true
    W.endFrame()
    -- a text box that ended (Esc, a click elsewhere) gave the focus up: take it back while the panel is open
    if SHELL.isOpen() then focusOn() end
  end

  wum.draw.on("screen", U.guard("draw", MAIN.draw))
end
