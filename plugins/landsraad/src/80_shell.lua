-- shell: the panel frame. Today an empty themed 1280x800 panel with a title and a close button; the mode strip, tabs
-- and footer of the design are drawn inside it by later fragments.
do
  local C = SKIN.C
  local DESIGN_W, DESIGN_H = 1280, 800
  local MAX_FRACTION = 0.92

  local open = false

  function SHELL.isOpen() return open end

  function SHELL.setOpen(on)
    on = on and true or false
    if on == open then return open end
    open = on
    U.emit("shell.open", open)
    return open
  end

  function SHELL.toggle() return SHELL.setOpen(not open) end

  -- The layout scale: the window height over 1080 times the uiScale setting, kept so the panel is at most 92 % of
  -- the window in both directions.
  function SHELL.scale()
    local ww, wh = wum.render.windowSize()
    local base = U.clamp(wh / 1080, 0.4, 2.5) * CFG.get("uiScale") / 100
    return math.min(base, MAX_FRACTION * wh / DESIGN_H, MAX_FRACTION * ww / DESIGN_W)
  end

  -- x0, y0, x1, y1 of the panel, centred.
  function SHELL.rect(s)
    s = s or SHELL.scale()
    local ww, wh = wum.render.windowSize()
    local w, h = DESIGN_W * s, DESIGN_H * s
    local x0, y0 = math.floor((ww - w) / 2), math.floor((wh - h) / 2)
    return x0, y0, x0 + w, y0 + h
  end

  function SHELL.draw()
    if not open then return end
    local s = SKIN.s
    local x0, y0, x1, y1 = SHELL.rect(s)
    -- one region over the whole panel: a click inside it never reaches the menu underneath
    W.region("shell.panel", x0, y0, x1, y1, "arrow")
    SKIN.nine("panel", x0, y0, x1, y1)
    SKIN.text(x0 + 28 * s, y0 + 14 * s, "LANDSRAAD", 34 * s, C.title, {kind = "display"})
    local size = 36 * s
    if W.iconButton("shell.close", "close", x1 - size - 18 * s, y0 + 14 * s, size) then SHELL.setOpen(false) end
  end
end
