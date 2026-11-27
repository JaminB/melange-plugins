-- presets tab (84_presets): the preset files of Documents\Melange\rules\presets (or [Rules] Dir) as a list with their
-- validity, and Load, Save (overwrite, asks again), Save as, Rename, Duplicate, Delete (asks again) and Paste preset
-- (melange-rules-1 JSON from the clipboard, validated, the path errors listed). All of it goes through
-- wum.rules.presets, so the same files serve the MCP and the AI tab.
do
  local C = SKIN.C
  local PRE = {}
  ST.PRESETS = PRE

  local CONFIRM_MS, REFRESH_MS, MAX_DOC = 5000, 3000, 24 * 1024
  local DEFAULT_DIR = "Documents\\Melange\\rules\\presets"

  local nameBox = W.newText("presets.name", "")
  local renameBox = W.newText("presets.rename", "")
  local renaming = nil              -- slug being renamed
  local renameFocus = false         -- give the rename box the keyboard when it is next drawn
  local confirm = {}                -- "save" | "del:<slug>" | "as:<name>" -> U.now() of the first click
  local listCache, listAt = nil, -1e9
  local scroll = 0
  local armed = false               -- "Paste preset" was clicked: the next paste is a preset
  PRE.message = nil                 -- {kind = "ok"|"error"|"info", text, lines = {...}}

  local function api() return wum.rules and wum.rules.presets end

  local function say(kind, text, lines)
    PRE.message = {kind = kind, text = U.trim(text, 200), lines = lines, at = U.now()}
  end

  local CODES = {
    exists = "A preset with that name already exists.",
    full = "The folder holds 200 presets, the limit.",
    ["bad-name"] = "Use letters or digits in the name (80 characters at most).",
    ["not-found"] = "That preset is gone.",
    io = "The presets folder could not be written.",
    invalid = "The rules are not valid.",
  }

  local function problemLines(problems, max)
    local lines = {}
    for i, p in ipairs(type(problems) == "table" and problems or {}) do
      if i > (max or 8) then
        lines[#lines + 1] = "+" .. (#problems - (max or 8)) .. " more"
        break
      end
      lines[#lines + 1] = ST.problemText({p})
    end
    return lines
  end

  local function fail(what, code, problems)
    local text = what .. ": " .. (CODES[code] or tostring(code))
    say("error", text, problems and problemLines(problems) or nil)
    return false, code
  end

  ---------------------------------------------------------------- the list

  function PRE.invalidate() listAt = -1e9 end

  function PRE.list()
    local n = U.now()
    if not listCache or n - listAt > REFRESH_MS then
      listCache, listAt = ST.userPresets(), n
    end
    return listCache
  end

  function PRE.dir()
    local a = api()
    local d = a and a.dir
    if type(d) == "function" then
      local ok, v = pcall(d)
      d = ok and v or nil
    end
    if type(d) == "string" and d ~= "" then return d end
    return DEFAULT_DIR
  end

  local function find(slug)
    for _, p in ipairs(PRE.list()) do
      if p.slug == slug then return p end
    end
  end

  ---------------------------------------------------------------- operations

  -- Saves the document on show (the host's, on a peer) under `name`. Returns true, slug | false, code.
  function PRE.saveAs(name, overwrite)
    name = U.trim(name, 80)
    local a = api()
    if name == "" then return fail("Not saved", "bad-name") end
    if not a or type(a.save) ~= "function" then return fail("Not saved", "io") end
    local view = ST.view()
    if not view then return fail("Not saved", "invalid") end
    local d = U.copy(view)
    d.name = name
    local ok, done, slug, problems = pcall(a.save, name, d, overwrite == true)
    PRE.invalidate()
    if not ok then
      say("error", "Not saved: " .. tostring(done))
      return false, "error"
    end
    if done ~= true then return fail("Not saved", slug, problems) end
    if not ST.readonly() then ST.preset = {slug = slug, name = name} end
    say("ok", "Saved \"" .. name .. "\".")
    return true, slug
  end

  -- Overwrites the preset loaded last with the document on show.
  function PRE.save()
    local pr = ST.preset
    if not pr or not pr.slug then return false, "none" end
    return PRE.saveAs(pr.name or pr.slug, true)
  end

  function PRE.load(slug)
    local ok, why = ST.loadPreset(slug)
    if ok then say("ok", "Loaded \"" .. tostring(ST.preset and ST.preset.name or slug) .. "\".") end
    return ok, why
  end

  function PRE.rename(slug, newName)
    newName = U.trim(newName, 80)
    local a = api()
    if not a or type(a.rename) ~= "function" then return fail("Not renamed", "io") end
    local ok, done, slug2 = pcall(a.rename, slug, newName)
    PRE.invalidate()
    if not ok then
      say("error", "Not renamed: " .. tostring(done))
      return false, "error"
    end
    if done ~= true then return fail("Not renamed", slug2) end
    if ST.preset and ST.preset.slug == slug then ST.preset = {slug = slug2, name = newName} end
    say("ok", "Renamed to \"" .. newName .. "\".")
    return true, slug2
  end

  -- A copy under "<name> copy", "<name> copy 2", ... that does not exist yet.
  function PRE.duplicate(slug)
    local a = api()
    if not a or type(a.load) ~= "function" or type(a.save) ~= "function" then return fail("Not copied", "io") end
    local ok, d, name = pcall(a.load, slug)
    if not ok or type(d) ~= "table" then return fail("Not copied", "not-found") end
    name = (type(name) == "string" and name ~= "") and name or slug
    for i = 1, 30 do
      local try = U.trim(name .. (i == 1 and " copy" or (" copy " .. i)), 80)
      d.name = try
      local ok2, done, s2, problems = pcall(a.save, try, d, false)
      if ok2 and done == true then
        PRE.invalidate()
        say("ok", "Copied to \"" .. try .. "\".")
        return true, s2
      end
      if not (ok2 and s2 == "exists") then
        PRE.invalidate()
        return fail("Not copied", ok2 and s2 or "io", problems)
      end
    end
    return fail("Not copied", "exists")
  end

  function PRE.delete(slug)
    local a = api()
    if not a or type(a.delete) ~= "function" then return fail("Not deleted", "io") end
    local p = find(slug)
    local ok, done, code = pcall(a.delete, slug)
    PRE.invalidate()
    if not ok then
      say("error", "Not deleted: " .. tostring(done))
      return false, "error"
    end
    if done ~= true then return fail("Not deleted", code) end
    if ST.preset and ST.preset.slug == slug then ST.preset = nil end
    say("ok", "Deleted \"" .. tostring(p and p.name or slug) .. "\".")
    return true
  end

  -- Takes pasted text as a preset: validated first (errors listed by path), then saved under its own name (or
  -- "Pasted preset"), made unique when that name is taken. Returns true, slug | false, "invalid".
  function PRE.paste(text)
    text = type(text) == "string" and text:gsub("^\239\187\191", ""):match("^%s*(.-)%s*$") or ""
    armed = false
    if text == "" then
      say("error", "The clipboard holds no text.")
      return false, "empty"
    end
    if #text > MAX_DOC then
      say("error", "That is more than 24 KB: it is not a rules preset.")
      return false, "too-big"
    end
    local ok, valid, problems = ST.call("validate", text)
    if not ok then
      say("error", "Could not check the preset: " .. tostring(valid))
      return false, "error"
    end
    if valid ~= true then
      local lines = problemLines(problems)
      if #lines == 0 then lines[1] = "format: not a melange-rules-1 document" end
      say("error", "That is not a valid preset (" .. #lines .. (#lines == 1 and " problem" or " problems") .. ")", lines)
      return false, "invalid"
    end
    local a = api()
    if not a or type(a.save) ~= "function" then return fail("Not saved", "io") end
    local name = U.trim(text:match('"name"%s*:%s*"([^"]*)"') or "", 80)
    if name == "" then name = "Pasted preset" end
    for i = 1, 30 do
      local try = i == 1 and name or U.trim(name .. " " .. i, 80)
      local ok2, done, slug, perr = pcall(a.save, try, text, false)
      if ok2 and done == true then
        PRE.invalidate()
        say("ok", "Pasted preset saved as \"" .. try .. "\".")
        return true, slug
      end
      if not (ok2 and slug == "exists") then
        PRE.invalidate()
        return fail("Not saved", ok2 and slug or "io", perr)
      end
    end
    return fail("Not saved", "exists")
  end

  function PRE.armPaste() armed = true end
  function PRE.isArmed() return armed end

  local prevPaste = W.onPaste
  W.onPaste = function(text)
    if SHELL.isOpen() and SHELL.tab == "presets" and not SHELL.modal() then
      PRE.paste(text)
      return
    end
    if prevPaste then prevPaste(text) end
  end

  U.on("shell.open", function(open)
    if open then PRE.invalidate() end
  end)

  ---------------------------------------------------------------- the confirm timers

  local function pending(key)
    local t = confirm[key]
    if t and U.now() - t < CONFIRM_MS then return true end
    confirm[key] = nil
    return false
  end

  -- true when the action should run now: the confirmation is on (or off in the settings), else it starts one.
  local function confirmed(key, needed)
    if not needed then return true end
    if pending(key) then
      confirm[key] = nil
      return true
    end
    confirm[key] = U.now()
    return false
  end

  ---------------------------------------------------------------- drawing

  local function dateText(t)
    t = U.num(t)
    if not t or t <= 0 then return "" end
    local ok, s = pcall(os.date, "%Y-%m-%d", math.floor(t))
    return ok and s or ""
  end

  local function modeTitle(id)
    local m = ST.mode(id)
    return m and m.title or tostring(id or "?")
  end

  local function visibleList(q)
    local out = {}
    for _, p in ipairs(PRE.list()) do
      if SHELL.matches(q, p.name, p.slug, modeTitle(p.mode), p.mode) then out[#out + 1] = p end
    end
    return out
  end

  local function drawRow(p, x0, y0, x1, y1, sc, idx)
    local h = y1 - y0
    local ro = ST.readonly()
    local valid = p.valid ~= false
    if idx % 2 == 0 then SKIN.rect(x0 + 8 * sc, y0, x1 - 8 * sc, y1 - 2 * sc, C.black, 0.12) end
    local dot = 12 * sc
    SKIN.rect(x0 + 22 * sc, y0 + (h - dot) / 2, x0 + 22 * sc + dot, y0 + (h + dot) / 2, valid and C.ok or C.error)
    local bw, gap = 92 * sc, 6 * sc
    local bx = x1 - 20 * sc - (4 * bw + 3 * gap)
    local tx = x0 + 46 * sc
    local room = bx - tx - 12 * sc
    local rid = "presets.r." .. ST.MODE.shortId(p.slug)
    local isRen = renaming == p.slug
    if isRen then
      if renameFocus then
        renameFocus = false
        W.focusText(renameBox)
      end
      local r = W.textbox(renameBox, tx, y0 + 6 * sc, tx + math.min(room, 420 * sc), y1 - 8 * sc,
        {placeholder = "New name", size = 18 * sc})
      if r == "submit" then
        if PRE.rename(p.slug, renameBox.text) then renaming = nil end
      end
      if W.button(rid .. ".ok", bx, y0 + 6 * sc, bx + bw, y1 - 8 * sc, "OK", {size = 17 * sc, on = true}) then
        if PRE.rename(p.slug, renameBox.text) then renaming = nil end
      end
      if W.button(rid .. ".cancel", bx + bw + gap, y0 + 6 * sc, bx + 2 * bw + gap, y1 - 8 * sc, "Cancel", {size = 17 * sc}) then
        renaming = nil
        W.blur()
      end
    else
      local name = tostring(p.name or p.slug)
      SKIN.text(tx, y0 + 5 * sc, name, 20 * sc, valid and C.cream or C.offText, {maxWidth = room - 90 * sc})
      if ST.preset and ST.preset.slug == p.slug then
        local nw = math.min(SKIN.measure(name, 20 * sc, "body"), room - 90 * sc)
        SKIN.badge(tx + nw + 10 * sc, y0 + 7 * sc, "LOADED", 11 * sc, C.seek)
      end
      local sub
      if valid then
        local n = U.num(p.changes)
        sub = modeTitle(p.mode) .. (n and (" | " .. n .. (n == 1 and " change" or " changes")) or "")
        local d = dateText(p.modified)
        if d ~= "" then sub = sub .. " | " .. d end
      else
        local first = type(p.errors) == "table" and p.errors[1]
        sub = "Invalid: " .. (first and ST.problemText({first}) or "the file does not validate")
        if type(p.errors) == "table" and #p.errors > 1 then sub = sub .. " (+" .. (#p.errors - 1) .. ")" end
      end
      SKIN.text(tx, y0 + 33 * sc, sub, 14 * sc, valid and C.offText or C.error, {maxWidth = room})
      local by0, by1 = y0 + 8 * sc, y1 - 10 * sc
      if W.button(rid .. ".load", bx, by0, bx + bw, by1, "Load", {size = 17 * sc, enabled = valid and not ro}) then
        PRE.load(p.slug)
      end
      if W.button(rid .. ".rename", bx + bw + gap, by0, bx + 2 * bw + gap, by1, "Rename", {size = 17 * sc}) then
        renaming = p.slug
        renameBox.text, renameBox.caret, renameBox.anchor = tostring(p.name or p.slug), #tostring(p.name or p.slug), nil
        renameFocus = true
      end
      if W.button(rid .. ".copy", bx + 2 * (bw + gap), by0, bx + 3 * bw + 2 * gap, by1, "Duplicate", {size = 15 * sc, enabled = valid}) then
        PRE.duplicate(p.slug)
      end
      local ckey = "del:" .. p.slug
      local sure = pending(ckey)
      if W.button(rid .. ".del", bx + 3 * (bw + gap), by0, bx + 4 * bw + 3 * gap, by1, sure and "Sure?" or "Delete",
        {size = 17 * sc, on = sure}) then
        if confirmed(ckey, CFG.get("confirmDelete")) then PRE.delete(p.slug) end
      end
    end
  end

  local function draw(x0, y0, x1, y1, ctx)
    local sc = SKIN.s
    local pad = 22 * sc
    local ro = ctx.readonly
    -- toolbar
    local ty0, ty1 = y0 + 12 * sc, y0 + 58 * sc
    local bx = x0 + pad
    local r = W.textbox(nameBox, bx, ty0, bx + 380 * sc, ty1, {placeholder = "Preset name", size = 18 * sc})
    bx = bx + 392 * sc
    local name = U.trim(nameBox.text, 80)
    local asKey = "as:" .. name:lower()
    local overwriting = pending(asKey)
    local doSaveAs = W.button("presets.saveas", bx, ty0, bx + 150 * sc, ty1, overwriting and "Overwrite?" or "Save as",
      {size = 18 * sc, enabled = name ~= "" and ST.view() ~= nil, on = overwriting})
    if r == "submit" and name ~= "" then doSaveAs = true end
    if doSaveAs then
      local ok, code = PRE.saveAs(name, overwriting)
      if ok then
        confirm[asKey] = nil
        nameBox.text, nameBox.caret, nameBox.anchor = "", 0, nil
        W.blur()
      elseif code == "exists" then
        confirm[asKey] = U.now()
        say("info", "\"" .. name .. "\" exists: click Overwrite? to replace it.")
      end
    end
    bx = bx + 162 * sc
    local loaded = ST.preset and ST.preset.slug and find(ST.preset.slug)
    local sureSave = pending("save")
    if W.button("presets.save", bx, ty0, bx + 150 * sc, ty1, sureSave and "Overwrite?" or "Save",
      {size = 18 * sc, enabled = loaded ~= nil and not ro, on = sureSave}) then
      if confirmed("save", true) then PRE.save() end
    end
    local px1 = x1 - pad
    if W.button("presets.paste", px1 - 190 * sc, ty0, px1, ty1, armed and "Press Ctrl+V" or "Paste preset",
      {size = 18 * sc, on = armed}) then
      armed = not armed
      if armed then say("info", "Press Ctrl+V to paste a preset (melange-rules-1 JSON from the clipboard).") end
    end
    -- the message line and the folder
    local msg = PRE.message
    if msg and U.now() - msg.at > 20000 and not msg.lines then msg = nil end
    local my = y0 + 64 * sc
    local rgb = C.cream
    if msg then rgb = msg.kind == "error" and C.error or (msg.kind == "ok" and C.ok or C.gold) end
    if msg then
      SKIN.text(x0 + pad, my, msg.text, 17 * sc, rgb, {vcenter = 26 * sc, maxWidth = x1 - x0 - 2 * pad})
    elseif ro then
      SKIN.text(x0 + pad, my, "Read-only rules: Save as keeps the host's rules as your own preset.", 17 * sc, C.gold,
        {vcenter = 26 * sc, maxWidth = x1 - x0 - 2 * pad})
    end
    local fy = y1 - 30 * sc
    SKIN.text(x0 + pad, fy, "Folder: " .. PRE.dir(), 14 * sc, C.offText, {vcenter = 24 * sc, maxWidth = x1 - x0 - 2 * pad})
    -- the list
    local ly0, ly1 = y0 + 96 * sc, fy - 4 * sc
    local rid = "presets.body"
    W.region(rid, x0, ly0, x1, ly1, "arrow")
    local rows = visibleList(ctx.query)
    local lines = msg and msg.lines or {}
    local rowH, lineH = 58 * sc, 22 * sc
    local extra = #lines > 0 and (#lines * lineH + 12 * sc) or 0
    local total = extra + #rows * rowH + 10 * sc
    local maxScroll = math.max(0, total - (ly1 - ly0))
    scroll = U.clamp(scroll - W.wheel(rid) * rowH, 0, maxScroll)
    SKIN.clip(x0, ly0, x1, ly1)
    local y = ly0 - scroll
    if #lines > 0 then
      for i, ln in ipairs(lines) do
        SKIN.text(x0 + pad + 14 * sc, y + (i - 1) * lineH, ln, 16 * sc, C.error, {vcenter = lineH, maxWidth = x1 - x0 - 2 * pad - 14 * sc})
      end
      y = y + extra
    end
    if #rows == 0 then
      if ctx.query ~= "" then
        SHELL.fx.empty(x0, y, x1, ly1, nil, "Nothing matches \"" .. ctx.query .. "\".", "")
      else
        SHELL.fx.empty(x0, y, x1, ly1, "download", "No presets yet",
          "Type a name and press Save as to keep these rules. Paste preset takes one that somebody sent you.")
      end
    end
    for i, p in ipairs(rows) do
      local ry = y + (i - 1) * rowH
      if ry + rowH > ly0 and ry < ly1 then drawRow(p, x0, ry, x1, ry + rowH, sc, i) end
    end
    SKIN.clipEnd()
  end

  SHELL.setTab("presets", {label = "Presets", order = 40, draw = draw, count = function(q) return #visibleList(q) end})
end
