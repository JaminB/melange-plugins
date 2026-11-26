-- main: the "screen" draw callback, the open hotkey and the keyboard focus. While the panel is open it holds
-- wum.input.focus(true), so keys never reach the frontend menus underneath; Esc closes it.
do
  local function focusOn()
    if not W.focused() then pcall(wum.input.focus, true) end
  end

  local function focusOff()
    W.blur()
    pcall(wum.input.focus, false)
  end

  U.on("hotkey", function(name)
    if name == "open" then SHELL.toggle() end
  end)

  U.on("shell.open", function(open)
    if open then
      focusOn()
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
    if key == "ESCAPE" or key == "ESC" then
      -- Esc first ends a focused text box (the widgets handle it); otherwise it closes the panel
      if not W.focused() then SHELL.setOpen(false) end
    elseif not p.ctrl and not p.alt and not p.shift and not p["repeat"] and bare(CFG.hotkeyKey()) == key then
      SHELL.setOpen(false)
    end
  end))

  local pieces = {
    {"draw.shell", function() SHELL.draw() end},
    {"draw.popover", function() W.drawPopover() end},
  }
  for _, p in ipairs(pieces) do p[2] = U.guard(p[1], p[2]) end

  function MAIN.draw()
    SKIN.ensure()
    SKIN.s = SHELL.scale()
    W.beginFrame()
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
