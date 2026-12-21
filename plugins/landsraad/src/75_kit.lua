-- kit: the controls the one-page panel needs on top of the vendored widgets (70_widgets stays as Holo ships it): a row of
-- choices, a stepper in one piece, the big button, the side square, a paragraph, a list with explanations, and the yellow
-- ring that the arrow keys move.
--
-- The ring works on whatever claims a mouse region with a hand or a text cursor, so every control has it without knowing:
-- W.region, W.clicked and W.wheel are wrapped here. A press with Enter is a click in the middle of the control.
do
  local C = SKIN.C
  local FX = SHELL.fx
  local KIT = {}
  SHELL.kit = KIT

  KIT.SIDE = {0xD8383F, 0x2F7FE8, 0x2FAE3A, 0xD39A00}
  KIT.SOFT = 0xB9C6D6
  local LETTER = {"A", "B", "C", "D"}
  function KIT.letter(i) return LETTER[i] or tostring(i) end

  ---------------------------------------------------------------- the keyboard ring

  local spots, order = {}, {}        -- what can be pressed in this frame: id -> {id, x0, y0, x1, y1}
  local last = {}                    -- the same of the frame before (the keys come between two frames)
  local at, ringAt = nil, -1e9       -- the id the ring is on, and when a key moved it last
  local pressId = nil                -- the id Enter pressed, until its control takes it
  local area, scrollBy = nil, 0      -- the scroll area of this page: {id, x0, y0, x1, y1}
  local skip = false                 -- the control being drawn is switched off: no ring on it

  local region, clicked, wheel, button, iconButton, link = W.region, W.clicked, W.wheel, W.button, W.iconButton, W.link

  function W.region(id, x0, y0, x1, y1, cursor)
    local got = region(id, x0, y0, x1, y1, cursor)
    -- (no cursor, as while the game's demo plays behind the menus: nothing to click, but the keys still work)
    if (got or (W.mx == nil and W.active and x1 > x0 and y1 > y0)) and not skip and cursor ~= "arrow" and SHELL.isOpen and SHELL.isOpen() then
      if not spots[id] then order[#order + 1] = id end
      spots[id] = {id = id, x0 = x0, y0 = y0, x1 = x1, y1 = y1}
    end
    return got
  end

  function W.clicked(id)
    if pressId == id and W.active then
      pressId = nil
      local s = spots[id] or last[id]
      return s and {x = (s.x0 + s.x1) / 2, y = (s.y0 + s.y1) / 2} or {}
    end
    return clicked(id)
  end

  function W.wheel(id)
    local d = wheel(id)
    if scrollBy ~= 0 and area and area.id == id then
      d, scrollBy = d + scrollBy, 0
    end
    return d
  end

  function W.button(id, x0, y0, x1, y1, label, o)
    skip = o ~= nil and o.enabled == false
    local hit = button(id, x0, y0, x1, y1, label, o)
    skip = false
    return hit
  end
  function W.iconButton(id, icon, x, y, size, enabled, on)
    skip = enabled == false
    local hit = iconButton(id, icon, x, y, size, enabled, on)
    skip = false
    return hit
  end
  -- a link keeps a thin line under it, so it reads as one before the cursor is on it
  function W.link(id, x, y, label, size, o)
    local off = o ~= nil and o.enabled == false
    skip = off
    local hit = link(id, x, y, label, size, o)
    skip = false
    if not off then
      local w, h = SKIN.measure(label, size, "body")
      local x0 = (o and o.align == "right") and x - w or x
      wum.draw.hudLine(x0, y + h + 1, x0 + w, y + h + 1, SKIN.col(C.gold, 0.5), math.max(1, SKIN.s))
    end
    return hit
  end

  -- The list in front of everything, while one is open: the ring stays in it.
  local popId = nil
  local toggle = W.togglePopover
  function W.togglePopover(id, ...)
    popId = id
    return toggle(id, ...)
  end
  function KIT.inList(id) return popId ~= nil and id:sub(1, #popId + 1) == popId .. "#" end

  -- The scroll area the arrow keys move when the ring has nowhere left to go in it.
  function KIT.scrollArea(id, x0, y0, x1, y1) area = {id = id, x0 = x0, y0 = y0, x1 = x1, y1 = y1} end

  function KIT.beginFrame()
    spots, order, area = {}, {}, nil
  end

  function KIT.endFrame()
    last = spots
    pressId = nil
    if not KIT.shown() then return end
    local s = spots[at]
    if s then FX.ring(s.x0, s.y0, s.x1, s.y1, C.title) end
  end

  -- true while the ring shows: the last thing the player used was a key, not the mouse.
  function KIT.shown() return at ~= nil and ringAt >= W.lastMove end
  function KIT.at() return KIT.shown() and at or nil end
  function KIT.focus(id) at = id end
  function KIT.drop() at, ringAt = nil, -1e9 end

  local function usable(id)
    if W.popoverOpen() and popId then return KIT.inList(id) end
    return true
  end

  -- The nearest control from the ring in a direction: how far it is that way counts once, how far off to the side twice.
  local function nearest(dx, dy)
    local s = last[at]
    local best, bd = nil, 1e18
    if not s then return nil end
    for id, o in pairs(last) do
      if id ~= at and usable(id) then
        local along, off
        if dx ~= 0 then
          along = dx > 0 and o.x0 - s.x1 or s.x0 - o.x1
          off = math.max(0, math.max(o.y0 - s.y1, s.y0 - o.y1)) + math.abs((o.y0 + o.y1) - (s.y0 + s.y1)) * 0.1
        else
          along = dy > 0 and o.y0 - s.y1 or s.y0 - o.y1
          off = math.max(0, math.max(o.x0 - s.x1, s.x0 - o.x1)) + math.abs((o.x0 + o.x1) - (s.x0 + s.x1)) * 0.1
        end
        local d = along + off * 2
        if along >= -2 and (d < bd or (d == bd and id < best)) then best, bd = id, d end
      end
    end
    return best
  end

  local function first()
    local want = SHELL.firstSpot and SHELL.firstSpot()
    if want and last[want] and usable(want) then return want end
    local best = nil
    for id, o in pairs(last) do
      if usable(id) then
        local b = best and last[best]
        if not b or o.y0 < b.y0 - 1 or (math.abs(o.y0 - b.y0) <= 1 and o.x0 < b.x0) then best = id end
      end
    end
    return best
  end

  local DIR = {UP = {0, -1}, DOWN = {0, 1}, LEFT = {-1, 0}, RIGHT = {1, 0}}

  -- Arrow keys, Tab and Enter for the ring. true when the key was used.
  function KIT.key(key, e)
    e = e or {}
    if W.focused() or e.ctrl or e.alt then return false end
    local d = DIR[key]
    local live = KIT.shown() and last[at] ~= nil and usable(at)
    if d then
      if not live then
        at = first()
      else
        local to = nearest(d[1], d[2])
        local s = last[at]
        local inArea = area and s.x0 >= area.x0 - 1 and s.x1 <= area.x1 + 1 and s.y0 >= area.y0 - 1 and s.y1 <= area.y1 + 1
        local t = to and last[to]
        if inArea and d[2] ~= 0 and not W.popoverOpen() and not (t and t.y0 >= area.y0 - 1 and t.y1 <= area.y1 + 1 and t.x0 >= area.x0 - 1) then
          -- nothing more in the list that way: scroll it; when it can't, the next press leaves it
          if KIT.scrolled ~= at then
            scrollBy, KIT.scrolled = -d[2], at
            ringAt = U.now()
            return true
          end
        end
        KIT.scrolled = nil
        if to then at = to end
      end
      ringAt = U.now()
      return at ~= nil
    elseif key == "TAB" then
      local list = {}
      for id, o in pairs(last) do if usable(id) then list[#list + 1] = o end end
      if #list == 0 then return false end
      table.sort(list, function(a, b)
        if math.abs(a.y0 - b.y0) > 6 then return a.y0 < b.y0 end
        if a.x0 ~= b.x0 then return a.x0 < b.x0 end
        return a.id < b.id
      end)
      local i = 0
      for n, o in ipairs(list) do if live and o.id == at then i = n end end
      at = live and list[(i - 1 + (e.shift and -1 or 1)) % #list + 1].id or first()
      ringAt = U.now()
      return true
    elseif (key == "RETURN" or key == "ENTER" or key == "NUMPADENTER") and live then
      if not e["repeat"] then pressId = at end
      ringAt = U.now()
      return true
    end
    return false
  end

  ---------------------------------------------------------------- drawing

  -- Wrapped text; returns the y below it.
  function KIT.para(x, y, text, size, rgb, width, lineH, max)
    local lines = SKIN.wrap(text, size, "body", width, max)
    for i, ln in ipairs(lines) do SKIN.text(x, y + (i - 1) * lineH, ln, size, rgb) end
    return y + #lines * lineH
  end

  -- The square that says which side a team is on: letter and colour both.
  function KIT.side(i, x, y, size)
    local s = SKIN.s
    SKIN.rect(x - 2 * s, y - 2 * s, x + size + 2 * s, y + size + 2 * s, C.black)
    SKIN.rect(x, y, x + size, y + size, KIT.SIDE[i] or C.off)
    SKIN.rect(x, y, x + size, y + size * 0.4, C.white, 0.14)
    SKIN.text(x + size / 2, y, KIT.letter(i), size * 0.62, C.white, {kind = "display", align = "center", vcenter = size})
  end

  -- Who plays a team, as a picture: a person's first letter, a computer, a phone.
  function KIT.who(kind, name, x, y, d)
    if kind == "person" then return SKIN.avatar(name, x, y, d) end
    SKIN.nine("well", x, y, x + d, y + d)
    SKIN.glyph(kind, x + d * 0.17, y + d * 0.17, d * 0.66, kind == "phone" and C.title or C.cream)
  end

  -- A button that stays bright while it is the chosen one of several. Returns true when pressed.
  function KIT.chip(id, x0, y0, x1, y1, label, on, size)
    local hit = W.button(id, x0, y0, x1, y1, on and "" or label, {size = size})
    if on then
      SKIN.nine("btn_hover", x0, y0, x1, y1)
      SKIN.text((x0 + x1) / 2, y0 - SKIN.s, label, size, C.title, {kind = "display", align = "center", vcenter = y1 - y0, maxWidth = x1 - x0 - 16 * SKIN.s})
    end
    return hit
  end

  -- A row of choices in one well, the chosen one raised and bright. items = {{label, value}...}; current = the value that is
  -- on. o: {enabled, size, widths (shares of the whole)}. The regions are <id>.1, <id>.2 and so on. Returns the value pressed, or nil.
  function KIT.seg(id, x0, y0, x1, y1, items, current, o)
    local s = SKIN.s
    local size = o and o.size or 17 * s
    local enabled = not (o and o.enabled == false)
    local total = 0
    for i = 1, #items do total = total + (o and o.widths and o.widths[i] or 1) end
    SKIN.nine("well", x0, y0, x1, y1)
    local x, pick = x0, nil
    for i, it in ipairs(items) do
      local w = (x1 - x0) * (o and o.widths and o.widths[i] or 1) / total
      local rid = id .. "." .. i
      local on = it[2] == current
      local st = "normal"
      if enabled then
        W.region(rid, x, y0, x + w, y1)
        st = W.state(rid, x, y0, x + w, y1, true)
      end
      if on then SKIN.nine(enabled and "btn_hover" or "btn_press", x, y0, x + w, y1)
      elseif st == "hover" or st == "press" then SKIN.rect(x + 4 * s, y0 + 4 * s, x + w - 4 * s, y1 - 4 * s, C.btnHover, 0.5) end
      SKIN.text(x + w / 2, y0 - s, it[1], size, on and C.title or (st == "hover" and C.cream or KIT.SOFT),
        {kind = "display", align = "center", vcenter = y1 - y0, maxWidth = w - 8 * s})
      if enabled and W.clicked(rid) and not on then pick = it[2] end
      x = x + w
    end
    return pick
  end

  -- [-] value [+] from x0 to x1, repeating while held. Returns -1, 0 or 1 and how many at once.
  function KIT.step(id, x0, y0, x1, y1, text, canDec, canInc, o)
    local s = SKIN.s
    local h = y1 - y0
    SKIN.nine("panel_dark", x0 + h * 0.7, y0, x1 - h * 0.7, y1)
    SKIN.text((x0 + x1) / 2, y0, text, o and o.size or 19 * s, o and o.rgb or C.cream,
      {kind = "display", align = "center", vcenter = h, maxWidth = x1 - x0 - 2 * h - 4 * s})
    local hold = ST.MODE.holdButton
    local dir, mult = 0, 1
    local n, m = hold(id .. ".dec", x0, y0, x0 + h, y1, "-", canDec, 22 * s)
    if n > 0 then dir, mult = -1, m end
    n, m = hold(id .. ".inc", x1 - h, y0, x1, y1, "+", canInc, 22 * s)
    if n > 0 then dir, mult = 1, m end
    return dir, mult
  end

  -- The one big button of a page (Start match), in its own colour. Returns true when pressed.
  function KIT.big(id, x0, y0, x1, y1, label, o)
    local s = SKIN.s
    local enabled = not (o and o.enabled == false)
    if enabled then W.region(id, x0, y0, x1, y1) end
    local st = W.state(id, x0, y0, x1, y1, enabled)
    local tint = not enabled and C.off or (st == "press" and 0xD98F1E or (st == "hover" and 0xFFC85C or 0xFFB63A))
    SKIN.nine("bar_fill", x0, y0, x1, y1, {tint = C.black})
    SKIN.nine("bar_fill", x0 + 3 * s, y0 + 3 * s, x1 - 3 * s, y1 - 3 * s, {tint = tint})
    local size = o and o.size or 27 * s
    local icon = o and o.icon
    local is = icon and size * 1.25 or 0
    local tw = math.min(SKIN.measure(label, size, "display"), x1 - x0 - is - 30 * s)
    local left = (x0 + x1 - tw - is - (icon and 8 * s or 0)) / 2
    if icon then SKIN.icon(icon, left, y0 + (y1 - y0 - is) / 2, is, enabled and "hover" or "off") end
    SKIN.text(left + (icon and is + 8 * s or 0), y0, label, size, enabled and C.white or C.offText,
      {kind = "display", vcenter = y1 - y0, maxWidth = tw + 2 * s})
    return W.clicked(id) ~= nil and enabled
  end

  -- A message in a well: an icon, up to two lines, and a button that does something about it. m = {icon, text, rgb, label, fn}.
  function KIT.message(id, x0, y0, x1, y1, m)
    local s = SKIN.s
    local h = y1 - y0
    SKIN.nine("well", x0, y0, x1, y1)
    SKIN.icon(m.icon or "warning", x0 + 12 * s, y0 + (h - 30 * s) / 2, 30 * s)
    local right = x1 - 14 * s
    if m.label then
      local bw = math.max(120 * s, SKIN.measure(m.label, 16 * s, "display") + 36 * s)
      right = x1 - 8 * s - bw
      if W.button(id, right, y0 + 6 * s, x1 - 8 * s, y1 - 6 * s, m.label, {size = 16 * s}) then m.fn() end
    end
    local size = 16 * s
    local w = right - 12 * s - (x0 + 52 * s)
    if SKIN.measure(m.text, size, "body") <= w then
      SKIN.text(x0 + 52 * s, y0, m.text, size, m.rgb or C.cream, {vcenter = h, maxWidth = w})
    else
      local lines = SKIN.wrap(m.text, 15 * s, "body", w, 2)
      for i, ln in ipairs(lines) do
        SKIN.text(x0 + 52 * s, y0 + h / 2 + (i - 1 - #lines / 2) * 19 * s, ln, 15 * s, m.rgb or C.cream, {maxWidth = w})
      end
    end
  end

  -- A button that opens a list and returns what was picked, once.
  local picked = {}
  function KIT.pick(id, x0, y0, x1, y1, shown, list, o)
    local v = picked[id]
    picked[id] = nil
    if W.button(id, x0, y0, x1, y1, shown, {size = o and o.size or 16 * SKIN.s, enabled = not (o and o.enabled == false), icon = o and o.icon}) then
      KIT.list(id, x0, y0, x1, y1, type(list) == "function" and list() or list, o and o.title)
    end
    W.isOpen(id)
    return v
  end

  -- Opens a list whose pick KIT.pick or KIT.taken(id) returns.
  function KIT.list(id, x0, y0, x1, y1, list, title)
    W.togglePopover(id, x0, y0, x1, y1, list, function(x) picked[id] = x end, title)
  end
  function KIT.taken(id)
    local v = picked[id]
    picked[id] = nil
    W.isOpen(id)
    return v
  end

  function KIT.scrollbar(x, y0, y1, scroll, total)
    local h = y1 - y0
    if total <= h then return end
    local s = SKIN.s
    local th = math.max(24 * s, h * h / total)
    local ty = y0 + (h - th) * U.clamp(scroll / (total - h), 0, 1)
    SKIN.rect(x, ty, x + 4 * s, ty + th, C.light2, 0.95)
  end

  local PLURAL = {}
  -- "1 change", "3 changes"
  function KIT.n(n, one, many)
    local k = n .. one
    local t = PLURAL[k]
    if not t then
      t = n .. " " .. (n == 1 and one or many or (one .. "s"))
      PLURAL[k] = t
    end
    return t
  end
end
