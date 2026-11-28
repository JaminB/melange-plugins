-- W (src/70_widgets.lua): immediate-mode controls drawn with SKIN (adapted from Holo's). Every control claims its rect
-- with wum.input.region in the frame it is drawn, so its clicks never reach the game, and reads the melange.input.*
-- events Melange delivers to CHOAM only: a click is a press and a release in the same region, consumed by the control
-- drawn with that id in a later frame. Keyboard events (key, char, paste) are queued for the shell, which owns focus.
-- W.active = false draws controls without regions, hover or clicks (a faded terminal, or the pause menu over it).
do
  local C = SKIN.C
  local CLICK_TTL = 500            -- ms an unconsumed click waits for its control
  local TIP_DELAY = 450            -- ms the cursor rests on a control before its tooltip shows
  local MAX_LINE = 200             -- characters on a command line (45_cmd's MAX_INPUT)
  local MAX_KEYQ = 96

  W.active = true
  W.owner = nil                    -- set by the shell while it draws a panel: regions claimed meanwhile belong to it
  W.mx, W.my, W.src = nil, nil, nil

  local pressed = {}               -- region id -> {at, x, y} of the press we took, until its release
  local clicks = {}                -- region id -> {at, x, y, double}
  local wheel = {}                 -- region id -> notches
  local claimed = {}               -- region ids claimed this frame
  local rects = {}                 -- region id -> its last claimed rect (a release outside it is not a click)
  local owners = {}                -- region id -> W.owner when it was claimed (the panel it belongs to)
  local keyq = {}                  -- key, char and paste events while the shell holds focus
  local tip = nil                  -- {id, text, since} the tooltip under the cursor
  local tipShown = nil             -- the tooltip drawn last frame (tests)

  local function now() return U.now() end

  wum.events.on("melange.input.mouse", U.guard("w.mouse", function(p)
    local r = type(p.region) == "string" and p.region or nil
    if not r or (p.button ~= nil and p.button ~= "left") then return end
    U.touch()
    if p.down then
      pressed[r] = {at = now(), x = U.num(p.x), y = U.num(p.y), double = p.double == true}
      U.emit("w.press", r, owners[r], p)
    else
      -- Core sends the release to the region that took the press, wherever the cursor is now (a drag ends there);
      -- a double-click is flagged on its press.
      local pr, rc = pressed[r], rects[r]
      local x, y = U.num(p.x), U.num(p.y)
      if pr and rc and x and y and not (x >= rc[1] and x < rc[3] and y >= rc[2] and y < rc[4]) then pr = nil end
      if pr then clicks[r] = {at = now(), x = U.num(p.x), y = U.num(p.y), double = pr.double or p.double == true} end
      pressed = {}
      U.emit("w.release", r, p)
    end
  end))

  wum.events.on("melange.input.wheel", U.guard("w.wheel", function(p)
    local r, d = type(p.region) == "string" and p.region, U.num(p.delta)
    if r and d then
      wheel[r] = (wheel[r] or 0) + d
      U.touch()
    end
  end))

  -- Keys are queued only while the shell says the open window takes them (W.acceptKeys), and never during a short
  -- mute after a scene change: a closed terminal must not replay stale keys when it opens again.
  W.acceptKeys = false
  local muteUntil = -1
  function W.muteKeys(ms)
    muteUntil = U.now() + (ms or 500)
    keyq = {}
  end
  for _, name in ipairs{"key", "char", "paste"} do
    wum.events.on("melange.input." .. name, U.guard("w." .. name, function(p)
      if name == "key" then W.ctrl = p.ctrl == true and p.down ~= false end   -- best effort: a click with Ctrl held
      if W.acceptKeys and U.now() >= muteUntil and #keyq < MAX_KEYQ then
        p.kind = name
        keyq[#keyq + 1] = p
        U.touch()
      end
    end))
  end

  -- The queued keyboard events since the last call (the shell applies them to the active command line).
  function W.takeKeys()
    local q = keyq
    keyq = {}
    return q
  end
  function W.dropKeys() keyq = {} end
  -- A synthetic keyboard event (the debug hooks), queued after the real ones.
  function W.inject(e)
    e.injected = true
    if #keyq < MAX_KEYQ then keyq[#keyq + 1] = e end
    U.touch()
  end

  ---------------------------------------------------------------- frame

  function W.beginFrame()
    local ok, x, y, src = pcall(wum.input.cursor)
    if ok and type(x) == "number" and type(y) == "number" then
      W.mx, W.my, W.src = x, y, src
    else
      W.mx, W.my, W.src = nil, nil, nil
    end
    claimed = {}
    W.active = true
    local n = now()
    for id, c in pairs(clicks) do
      if n - c.at > CLICK_TTL then clicks[id] = nil end
    end
    tipShown = nil
  end

  function W.endFrame()
    -- a held press whose control is gone (the terminal closed under the mouse) is dropped
    for id in pairs(pressed) do
      if not claimed[id] then pressed[id] = nil end
    end
    wheel = {}
  end

  function W.inside(x0, y0, x1, y1)
    local x, y = W.mx, W.my
    return x ~= nil and x >= x0 and x < x1 and y >= y0 and y < y1
  end

  -- Claims a rect for this frame (renewed every frame while it shows). false while inactive or with no cursor: in a
  -- match without pointer mode the game keeps the mouse at the centre, so a region there would take the fire button.
  function W.region(id, x0, y0, x1, y1, cursor)
    if SKIN.recording() then SKIN.recordOp(W.regionAs, W.owner, id, x0, y0, x1, y1, cursor) end
    if not W.active or W.mx == nil or x1 <= x0 or y1 <= y0 then return false end
    claimed[id] = true
    rects[id] = {x0, y0, x1, y1}
    owners[id] = W.owner
    local ok, got = pcall(wum.input.region, id, x0, y0, x1, y1, {cursor = cursor or "hand"})
    return ok and got == true
  end

  -- A recorded region claim replayed (SKIN.cached): the owner it had when it was recorded.
  function W.regionAs(owner, id, x0, y0, x1, y1, cursor)
    local o = W.owner
    W.owner = owner
    local got = W.region(id, x0, y0, x1, y1, cursor)
    W.owner = o
    return got
  end

  function W.claimed(id) return claimed[id] == true end
  -- The rect a region was last claimed with (x0, y0, x1, y1), or nil (the harness clicks controls by id).
  function W.rectOf(id)
    local r = rects[id]
    if r then return r[1], r[2], r[3], r[4] end
  end

  -- Consumes a click on a region: the click table {x, y, double} or nil.
  function W.clicked(id)
    local c = clicks[id]
    if not c then return nil end
    clicks[id] = nil
    if not W.active then return nil end
    -- the control acts on it while it draws (often stopping there): its record must not outlive this frame
    SKIN.redrawIn(0)
    return c
  end

  -- The press on a region still held: {at, x, y} or nil.
  function W.held(id) return W.active and pressed[id] or nil end
  function W.anyHeld() return next(pressed) ~= nil end

  function W.wheel(id)
    local d = wheel[id]
    wheel[id] = nil
    if d then SKIN.redrawIn(0) end
    return d or 0
  end

  -- "off", "press", "hover" or "normal" for a control at a rect.
  function W.state(id, x0, y0, x1, y1, enabled)
    if enabled == false then return "off" end
    if not W.active then return "normal" end
    if pressed[id] then return "press" end
    if W.inside(x0, y0, x1, y1) then return "hover" end
    return "normal"
  end

  ---------------------------------------------------------------- tooltips

  -- Notes a tooltip for a control under the cursor; it shows after a short rest (W.drawTooltip draws it last).
  function W.tooltip(id, x0, y0, x1, y1, text)
    if SKIN.recording() then SKIN.recordOp(W.tooltip, id, x0, y0, x1, y1, text) end
    if not (W.active and text and W.inside(x0, y0, x1, y1)) then return end
    if tip and tip.id == id then
      tip.text, tip.seen = text, true
    else
      tip = {id = id, text = text, since = now(), seen = true}
    end
  end

  function W.drawTooltip()
    local t = tip
    if not t then return end
    if not t.seen then
      tip = nil
      return
    end
    t.seen = false
    if now() - t.since < TIP_DELAY or W.mx == nil then return end
    local s = SKIN.s
    local size = 14 * s
    local Wd, Hd = LAYOUT.windowSize()
    -- a long tip (a story's address) is cut with an ellipsis instead of running off the window
    local tw = math.min(SKIN.measure(t.text, size), Wd * 0.6)
    local w, h = tw + 28 * s, 34 * s
    local x0 = U.clamp(W.mx + 14 * s, 4 * s, Wd - w - 4 * s)
    local y0 = W.my + 22 * s
    if y0 + h > Hd - 4 * s then y0 = W.my - h - 8 * s end
    SKIN.nine("tooltip", x0, y0, x0 + w, y0 + h)
    SKIN.text(x0 + 14 * s, y0 - s, t.text, size, C.cream, {vcenter = h, maxWidth = tw + 2})
    tipShown = t.text
  end
  function W.tooltipShown() return tipShown end

  ---------------------------------------------------------------- buttons

  -- A keycap: colour "yellow" | "red" | "green" | "grey", with a label. o: {enabled, tip, size, sub = a second line
  -- under the label}. Returns true when
  -- clicked (and enabled); a disabled key still shows its tooltip.
  function W.key(id, color, x0, y0, x1, y1, label, o)
    local enabled = not (o and o.enabled == false)
    W.region(id, x0, y0, x1, y1, enabled and "hand" or "arrow")
    local st = W.state(id, x0, y0, x1, y1, enabled)
    if o and o.lit and st == "normal" then st = "hover" end
    SKIN.key(color, st, x0, y0, x1, y1, label, {size = o and o.size, sub = o and o.sub})
    if o and o.tip then W.tooltip(id, x0, y0, x1, y1, o.tip) end
    local c = W.clicked(id)
    return enabled and c ~= nil
  end

  -- An atlas icon as a button, `size` square at x, y. Returns true when clicked (and enabled).
  function W.iconButton(id, icon, x, y, size, o)
    local enabled = not (o and o.enabled == false)
    W.region(id, x, y, x + size, y + size)
    local st = W.state(id, x, y, x + size, y + size, enabled)
    if o and o.on and st == "normal" then st = "press" end
    SKIN.icon(icon, x, y, size, st)
    if o and o.tip then W.tooltip(id, x, y, x + size, y + size, o.tip) end
    local c = W.clicked(id)
    return enabled and c ~= nil
  end

  -- A text button on a dark chip (setup actions in SRC). Returns true when clicked (and enabled).
  function W.textButton(id, x0, y0, x1, y1, label, o)
    local enabled = not (o and o.enabled == false)
    W.region(id, x0, y0, x1, y1)
    local st = W.state(id, x0, y0, x1, y1, enabled)
    SKIN.nine(st == "hover" and "pill_hover" or "pill", x0, y0, x1, y1, {a = st == "off" and 0.5 or 1})
    SKIN.text((x0 + x1) / 2, y0 - SKIN.s, label, (o and o.size) or (y1 - y0) * 0.56,
      st == "hover" and C.pure or (enabled and C.white or C.off),
      {kind = "head", align = "center", vcenter = y1 - y0, maxWidth = x1 - x0 - 8})
    if o and o.tip then W.tooltip(id, x0, y0, x1, y1, o.tip) end
    local c = W.clicked(id)
    return enabled and c ~= nil
  end

  ---------------------------------------------------------------- command line editing

  local function prevChar(s, i)
    if i <= 0 then return 0 end
    i = i - 1
    while i > 0 do
      local b = s:byte(i + 1)
      if b < 0x80 or b >= 0xC0 then break end
      i = i - 1
    end
    return i
  end
  local function nextChar(s, i)
    if i >= #s then return #s end
    i = i + 1
    while i < #s do
      local b = s:byte(i + 1)
      if b < 0x80 or b >= 0xC0 then break end
      i = i + 1
    end
    return i
  end
  W.prevChar, W.nextChar = prevChar, nextChar

  -- The core sends keys.h names; the first alias is sent, but both spellings are accepted.
  local KEYS = {RETURN = "enter", ENTER = "enter", NUMPADENTER = "enter", BACK = "backspace", BACKSPACE = "backspace",
    DELETE = "delete", DEL = "delete", LEFT = "left", RIGHT = "right", HOME = "home", END = "end", UP = "up",
    DOWN = "down", ESCAPE = "esc", ESC = "esc", TAB = "tab", PRIOR = "pgup", PGUP = "pgup", NEXT = "pgdn",
    PGDN = "pgdn", A = "a"}

  function W.keyName(k)
    if type(k) ~= "string" then return nil end
    local u = k:upper()
    if KEYS[u] then return KEYS[u] end
    if u:match("^F%d%d?$") then return u end
    return nil
  end

  -- A command line: {text, caret (bytes)}.
  function W.newLine(text)
    text = text or ""
    return {text = text, caret = #text}
  end

  local function insert(st, ins)
    ins = ins:gsub("%c", " ")
    local room = MAX_LINE - (utf8.len(st.text) or #st.text)
    if room <= 0 then return false end
    if (utf8.len(ins) or #ins) > room then
      ins = ins:sub(1, utf8.offset(ins, room + 1) and utf8.offset(ins, room + 1) - 1 or #ins)
    end
    st.text = st.text:sub(1, st.caret) .. ins .. st.text:sub(st.caret + 1)
    st.caret = st.caret + #ins
    return true
  end
  W.lineInsert = insert

  -- Replaces the line (control characters become spaces; a trailing space is kept, the caret goes to the end).
  function W.lineSet(st, text)
    text = tostring(text or ""):gsub("%c", " ")
    if not utf8.len(text) then text = text:gsub("[\128-\255]", "") end
    if utf8.len(text) > MAX_LINE then text = text:sub(1, utf8.offset(text, MAX_LINE + 1) - 1) end
    st.text = text
    st.caret = #st.text
  end

  -- Applies one key, char or paste event to a line. Returns an action for the shell ("submit", "cancel", "up",
  -- "down", "tab", "pgup", "pgdn", "F1".."F12", "changed") or nil.
  function W.lineKey(st, e)
    if e.kind == "char" and type(e.text) == "string" then
      if e.text == "" or e.text:match("^%c+$") then return nil end
      insert(st, e.text)
      return "changed"
    elseif e.kind == "paste" and type(e.text) == "string" then
      insert(st, (e.text:gsub("[\r\n\t]+", " ")))
      return "changed"
    elseif e.kind ~= "key" or e.down == false then
      return nil
    end
    local k = W.keyName(e.key)
    if k == "enter" then return "submit"
    elseif k == "esc" then return "cancel"
    elseif k == "backspace" then
      if st.caret > 0 then
        local p
        if e.ctrl then
          -- Ctrl+Backspace: the word before the caret (and the spaces after it)
          p = st.caret
          while p > 0 and st.text:sub(p, p) == " " do p = p - 1 end
          while p > 0 and st.text:sub(p, p) ~= " " do p = p - 1 end
        else
          p = prevChar(st.text, st.caret)
        end
        st.text = st.text:sub(1, p) .. st.text:sub(st.caret + 1)
        st.caret = p
      end
      return "changed"
    elseif k == "delete" then
      if st.caret < #st.text then
        st.text = st.text:sub(1, st.caret) .. st.text:sub(nextChar(st.text, st.caret) + 1)
      end
      return "changed"
    elseif k == "left" then st.caret = prevChar(st.text, st.caret)
    elseif k == "right" then st.caret = nextChar(st.text, st.caret)
    elseif k == "home" then st.caret = 0
    elseif k == "end" then st.caret = #st.text
    elseif k == "up" or k == "down" or k == "tab" or k == "pgup" or k == "pgdn" then return k
    elseif k and k:match("^F%d") then return k
    end
    return nil
  end

  -- Draws a command line in its well: "> " prompt, the text in amber, a blinking caret while focused, and an
  -- optional dim hint after the text. o: {focused, hint, size, placeholder}.
  function W.drawLine(st, x0, y0, x1, y1, o)
    local s = SKIN.s
    local h = y1 - y0
    local size = (o and o.size) or math.max(12 * s, math.floor(h * 0.5 + 0.5))
    SKIN.nine("well", x0, y0, x1, y1)
    local px = x0 + 12 * s
    -- the typed line stays in the mono face and amber: the terminal's own accent inside the cartoon frame
    SKIN.text(px, y0, ">", size, C.cyan, {kind = "mono", vcenter = h})
    local tx0 = px + SKIN.measure("> ", size, "mono")
    local inner = x1 - 10 * s - tx0
    local cx = SKIN.measure(st.text:sub(1, st.caret), size, "mono")
    st.scroll = st.scroll or 0
    if cx - st.scroll > inner then st.scroll = cx - inner end
    if cx - st.scroll < 0 then st.scroll = cx end
    if st.scroll < 0 then st.scroll = 0 end
    SKIN.clip(tx0 - 2 * s, y0, x1 - 6 * s, y1)
    local tx = tx0 - st.scroll
    if st.text == "" and o and o.placeholder and not o.focused then
      SKIN.text(tx0, y0, o.placeholder, size, C.off, {kind = "mono", vcenter = h})
    else
      SKIN.text(tx, y0, st.text, size, C.amber, {kind = "mono", vcenter = h})
      if o and o.hint and o.hint ~= "" then
        SKIN.text(tx + SKIN.measure(st.text, size, "mono") + 8 * s, y0, o.hint, size, C.off, {kind = "mono", vcenter = h})
      end
    end
    if o and o.focused then SKIN.redrawIn(530 - U.now() % 530) end
    if o and o.focused and math.floor(U.now() / 530) % 2 == 0 then
      SKIN.rect(tx + cx, y0 + h * 0.2, tx + cx + math.max(2, 3 * s), y1 - h * 0.2, C.amber)
    end
    SKIN.clipEnd()
  end
end
