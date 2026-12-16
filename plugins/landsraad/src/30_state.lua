-- state: the rules document being edited (the mirror of the core draft), its undo stack of 50, change counting, the
-- re-base to another mode and the value texts the panel shows. Everything that reaches wum.rules goes through
-- here under pcall, so a missing or failing core call is a status line, never an error in a draw callback.
do
  local FORMAT = "melange-rules-1"
  local UNDO_MAX = 50

  local reg, modeIndex, fieldIndex, modIndex = nil, nil, nil, nil
  local doc, rev = nil, 0
  local undo, redo = {}, {}
  local byDoc = setmetatable({}, {__mode = "k"})     -- a document table -> its diff {list, n, ok}
  local weaponNames, weaponAt, weaponMode = nil, -1e9, nil

  ST.FORMAT, ST.UNDO_MAX = FORMAT, UNDO_MAX
  ST.status = nil                  -- {kind = "error" | "info", text, at}
  ST.preset = nil                  -- {slug, name}: the preset loaded last, what "Revert to preset" reloads

  local function rules(name, ...)
    local r = wum.rules
    local f = r and r[name]
    if type(f) ~= "function" then return false, "unavailable" end
    return pcall(f, ...)
  end
  ST.call = rules

  local function setStatus(kind, text)
    ST.status = text and {kind = kind, text = U.trim(text, 160), at = U.now()} or nil
  end
  ST.setStatus = setStatus

  ---------------------------------------------------------------- registry

  function ST.registry()
    if reg then return reg end
    local ok, r = rules("registry")
    if not ok or type(r) ~= "table" or type(r.modes) ~= "table" then return nil end
    reg, modeIndex, fieldIndex, modIndex = r, {}, {}, {}
    for _, m in ipairs(r.modes) do modeIndex[m.id] = m end
    for _, f in ipairs(r.fields or {}) do fieldIndex[f.name] = f end
    for _, m in ipairs(r.mods or {}) do modIndex[m.id] = m end
    return reg
  end

  -- The registry is read again the next time it is asked for (a mod got enabled, the panel opened).
  function ST.refresh()
    reg, weaponNames = nil, nil
    return ST.registry()
  end

  function ST.modes()
    local r = ST.registry()
    return r and r.modes or {}
  end

  function ST.mode(id)
    ST.registry()
    return modeIndex and modeIndex[id] or nil
  end

  function ST.field(name)
    ST.registry()
    return fieldIndex and fieldIndex[name] or nil
  end

  function ST.setting(modId, key)
    ST.registry()
    local m = modIndex and modIndex[modId]
    for _, s in ipairs(m and m.match or {}) do
      if s.key == key then return s end
    end
    local mode = nil
    for _, md in ipairs(reg and reg.modes or {}) do
      if md.mod == modId then mode = md end
    end
    for _, s in ipairs(mode and mode.settings or {}) do
      if s.key == key then return s end
    end
    return nil
  end

  -- The weapon rows of the core for the viewed document's mode, read at most every 30 s: {list, byKey, byCell,
  -- clones, rows = n}. Empty tables when the API is not there yet. A cell has at most one base row; a clone names the
  -- row it shares (clones[cell] = {{title, name, base = row}...}).
  function ST.weaponRows()
    local d = ST.view()
    local modeId = d and d.mode or nil
    local now = U.now()
    if weaponNames and weaponMode == modeId and now - weaponAt <= 30000 then return weaponNames end
    local rows = {list = {}, byKey = {}, byCell = {}, clones = {}}
    weaponNames, weaponAt, weaponMode = rows, now, modeId
    local ok, list = false, nil
    if modeId then ok, list = rules("weapons", modeId) end
    if not (ok and type(list) == "table") then ok, list = rules("weapons") end
    if ok and type(list) == "table" then
      for _, w in ipairs(list) do
        if type(w) == "table" and w.key then
          rows.list[#rows.list + 1] = w
          rows.byKey[w.key] = w
          if type(w.cell) == "number" and not rows.byCell[w.cell] then rows.byCell[w.cell] = w end
        end
      end
      for _, w in ipairs(rows.list) do
        for _, c in ipairs(type(w.clones) == "table" and w.clones or {}) do
          if type(c) == "table" and type(c.cell) == "number" then
            local at = rows.clones[c.cell] or {}
            rows.clones[c.cell] = at
            at[#at + 1] = {title = c.title or c.name, name = c.name, base = w}
          end
        end
      end
    end
    return rows
  end

  function ST.weapon(key)
    return ST.weaponRows().byKey[key]
  end

  function ST.frontendMode()
    local ok, key = rules("frontendScheme")
    if ok and type(key) == "string" and key ~= "" then
      local id = "vanilla/" .. key
      if ST.mode(id) then return id end
    end
    for _, m in ipairs(ST.modes()) do
      if m.id == "vanilla/FE.Scheme.Standard" then return m.id end
    end
    local first = ST.modes()[1]
    return first and first.id or "vanilla/FE.Scheme.Standard"
  end

  ---------------------------------------------------------------- the document

  local function blank(modeId, name)
    return {format = FORMAT, mode = modeId, name = name}
  end

  -- The draft of the core when there is one, else a blank document on the style the vanilla menu has picked.
  function ST.load()
    local ok, d, r = rules("draft")
    if ok and type(d) == "table" then
      doc, rev = U.copy(d), U.num(r) or 0
    else
      doc, rev = blank(ST.frontendMode()), U.num(r) or 0
    end
    undo, redo = {}, {}
    return doc
  end

  function ST.doc()
    if not doc then ST.load() end
    return doc
  end

  function ST.rev() return rev end
  function ST.modeId() return ST.doc().mode end

  function ST.readonly()
    return LOBBY.isPeer()
  end

  -- The document the panel shows: the host's in a lobby we do not own, else ours.
  function ST.view()
    if LOBBY.isPeer() then return LOBBY.doc() end
    return ST.doc()
  end

  function ST.viewMode()
    local d = ST.view()
    return d and ST.mode(d.mode) or nil, d and d.mode
  end

  -- {list, count, ok} of the changes of a document from its mode's defaults (or from the document `from`).
  function ST.changes(d, from)
    d = d or ST.view()
    if type(d) ~= "table" then return {}, 0, true end
    local key = d
    local hit = not from and byDoc[key]
    if hit then return hit[1], hit[2], hit[3] end
    local ok, list, n
    if from then ok, list, n = rules("diff", from, d) else ok, list, n = rules("diff", d) end
    local good = ok and type(list) == "table"
    if not good then list, n = {}, 0 end
    n = U.num(n) or #list
    if not from then byDoc[key] = {list, n, good} end
    return list, n, good
  end

  local function problemText(problems)
    local p = type(problems) == "table" and problems[1]
    if type(p) == "table" then
      local msg = tostring(p.message or p.code or "invalid")
      -- the core's messages often start with the path already ("scheme.TurnTime outside 5000..300000")
      if type(p.path) ~= "string" or p.path == "" or msg:sub(1, #p.path) == p.path then return msg end
      return p.path .. ": " .. msg
    end
    return tostring(problems or "invalid")
  end
  ST.problemText = problemText

  -- Takes the core's draft as ours (it changed behind our back: the MCP, the AI route, a second Landsraad).
  -- true when it differed.
  function ST.sync()
    if LOBBY.isPeer() then return false end
    local ok, d, r = rules("draft")
    if not ok or type(d) ~= "table" then return false end
    r = U.num(r) or 0
    if r == rev and doc then return false end
    if doc then
      undo[#undo + 1] = {doc = doc, label = "external change"}
      if #undo > UNDO_MAX then table.remove(undo, 1) end
      redo = {}
    end
    doc, rev = U.copy(d), r
    U.emit("state.changed", "external")
    return true
  end

  -- Writes a new document as the core draft. Returns true, or false and a reason ("readonly", "invalid", "conflict",
  -- "not-host", "error"); a status line says why.
  local function write(nd, useBase)
    local opts = (useBase and doc and rev > 0) and {baseRev = rev} or nil
    local ok, a, b, c = rules("setDraft", nd, opts)
    if not ok then
      setStatus("error", "The rules could not be saved: " .. tostring(a))
      return false, "error"
    end
    if a == true then
      rev = U.num(b) or rev + 1
      return true
    end
    if b == "conflict" then
      setStatus("error", "The draft changed elsewhere; your change was not applied")
      ST.sync()
      return false, "conflict"
    elseif b == "invalid" then
      setStatus("error", problemText(c))
      return false, "invalid", c
    elseif b == "not-host" then
      setStatus("error", "Only the host can change the rules")
      return false, "not-host"
    end
    setStatus("error", "The rules were refused: " .. tostring(b))
    return false, "error"
  end

  -- Makes nd the working document (one undo step labelled `label`). Returns true, or false and a reason.
  -- mergeKey: commits with the same key within a second and a half of each other are one undo step (a stepper held
  -- down, a run of clicks on one field).
  function ST.commit(nd, label, mergeKey)
    if ST.readonly() then return false, "readonly" end
    ST.doc()
    local ok, why, problems = write(nd, true)
    if not ok then return false, why, problems end
    local top, t = undo[#undo], U.now()
    if mergeKey and top and top.key == mergeKey and t - top.at < 1500 then
      top.at = t
    else
      undo[#undo + 1] = {doc = doc, label = label or "change", key = mergeKey, at = t}
    end
    if #undo > UNDO_MAX then table.remove(undo, 1) end
    redo = {}
    doc = U.copy(nd)
    setStatus(nil, nil)
    U.emit("state.changed", "commit", label)
    return true
  end

  -- Writes nd as the draft with no undo step of its own and no merge: a correction the panel makes by itself (the
  -- Teams tab's `slots` when the lobby's team count changes). Undo still goes back to the step before. The core
  -- publishes it like any edit, so the peers ack it again. Returns true, or false and a reason.
  function ST.amend(nd, label)
    if ST.readonly() then return false, "readonly" end
    ST.doc()
    local before = rev
    local ok, why, problems = write(nd, true)
    if not ok then return false, why, problems end
    doc = U.copy(nd)
    U.emit("state.changed", "amend", label, before)
    return true
  end

  function ST.undoDepth() return #undo end
  function ST.redoDepth() return #redo end
  function ST.undoLabel() return undo[#undo] and undo[#undo].label or nil end

  local function step(from, to)
    if ST.readonly() then return false end
    local e = table.remove(from)
    if not e then return false end
    local ok = write(e.doc, false)
    if not ok then
      from[#from + 1] = e
      return false
    end
    if undo[#undo] then undo[#undo].key = nil end
    to[#to + 1] = {doc = doc, label = e.label}
    if #to > UNDO_MAX then table.remove(to, 1) end
    doc = U.copy(e.doc)
    U.emit("state.changed", "undo", e.label)
    return true, e.label
  end

  function ST.undo() return step(undo, redo) end
  function ST.redo() return step(redo, undo) end

  ---------------------------------------------------------------- modes and presets

  -- The worms-per-team member is not the mode's: a new blank document on another mode keeps the working one's.
  local function carryTeams(nd)
    if doc and type(doc.teams) == "table" then nd.teams = U.copy(doc.teams) end
    return nd
  end

  -- Removes the value a problem path names ("weapons.Bazooka.ammo") and the tables it leaves empty. false when the
  -- path is not an override (the mode itself, say).
  local function prune(d, path)
    if type(path) ~= "string" then return false end
    local keys = {}
    for k in path:gmatch("[^%.]+") do keys[#keys + 1] = k end
    if keys[1] == "teams" and type(d.teams) == "table" then
      -- a teams problem ("teams.worms[2]", "teams.spawns") drops that member; the member itself when nothing is named
      local k = keys[2] and keys[2]:gsub("%[%d+%]$", "") or nil
      if k and d.teams[k] == nil then return false end
      if k then d.teams[k] = nil else d.teams = nil end
      if d.teams and next(d.teams) == nil then d.teams = nil end
      return true
    end
    if #keys < 2 or (keys[1] ~= "scheme" and keys[1] ~= "weapons" and keys[1] ~= "mods") then return false end
    local chain, t = {d}, d
    for i = 1, #keys - 1 do
      t = type(t) == "table" and t[keys[i]] or nil
      if type(t) ~= "table" then return false end
      chain[#chain + 1] = t
    end
    if chain[#chain][keys[#keys]] == nil then return false end
    chain[#chain][keys[#keys]] = nil
    for i = #chain, 2, -1 do
      if next(chain[i]) == nil then chain[i - 1][keys[i - 1]] = nil else break end
    end
    return true
  end

  -- Re-bases the draft on another mode. how = "keep": the player's changes stay on top of the new mode, minus what
  -- the new mode refuses (locked fields, a mod that is not there): returns true, dropped. how = "reset": a clean
  -- document on the new mode: true, 0.
  function ST.rebase(id, how)
    if ST.readonly() then return false, "readonly" end
    if not ST.mode(id) then return false, "unknown-mode" end
    local cur = ST.doc()
    local nd
    if how == "keep" then
      nd = U.copy(cur)
      nd.mode = id
      local dropped = 0
      for _ = 1, 4 do
        local ok, valid, problems = rules("validate", nd)
        if not ok or valid == true then break end
        local did = false
        for _, p in ipairs(type(problems) == "table" and problems or {}) do
          if prune(nd, p.path) then
            dropped = dropped + 1
            did = true
          end
        end
        if not did then break end
      end
      local ok, why = ST.commit(nd, "mode")
      if not ok then return false, why end
      return true, dropped
    end
    nd = carryTeams(blank(id))
    local ok, why = ST.commit(nd, "mode")
    ST.preset = nil
    if not ok then return false, why end
    return true, 0
  end

  -- A card was clicked: a clean draft re-bases at once; one with changes asks first (SHELL shows the modal).
  -- Returns "same", "ask", "done" or false.
  function ST.pickMode(id)
    if ST.readonly() then return false end
    if id == ST.modeId() then return "same" end
    local _, n = ST.changes(ST.doc())
    if n > 0 then
      SHELL.askRebase(id, n)
      return "ask"
    end
    local ok = ST.rebase(id, "reset")
    return ok and "done" or false
  end

  function ST.resetToMode()
    if ST.readonly() then return false end
    local ok = ST.commit(carryTeams(blank(ST.modeId())), "reset")
    if ok then ST.preset = nil end
    return ok
  end

  -- The built-in presets of the current mode ({id, label, values}) and the player's preset files.
  function ST.builtinPresets()
    local m = ST.mode(ST.modeId())
    return m and m.presets or {}
  end

  function ST.userPresets()
    local p = wum.rules and wum.rules.presets
    if type(p) ~= "table" or type(p.list) ~= "function" then return {} end
    local ok2, l = pcall(p.list)
    return ok2 and type(l) == "table" and l or {}
  end

  function ST.loadBuiltin(presetId)
    local m = ST.mode(ST.modeId())
    for _, p in ipairs(m and m.presets or {}) do
      if p.id == presetId then
        local nd = carryTeams(blank(m.id, p.label))
        -- a preset sets the mode's settings and game style fields (spice.md): a key that is not one of the mod's
        -- settings but is a scheme field goes under scheme
        if type(p.values) == "table" then
          for k, v in pairs(p.values) do
            if not (m.mod and ST.setting(m.mod, k)) and ST.field(k) then
              nd.scheme = nd.scheme or {}
              nd.scheme[k] = U.copy(v)
            elseif m.mod then
              nd.mods = nd.mods or {[m.mod] = {}}
              nd.mods[m.mod][k] = U.copy(v)
            end
          end
        end
        local ok = ST.commit(nd, "preset")
        if ok then ST.preset = {builtin = p.id, name = p.label} end
        return ok
      end
    end
    return false
  end

  function ST.loadPreset(slug)
    local p = wum.rules and wum.rules.presets
    if type(p) ~= "table" or type(p.load) ~= "function" then return false, "unavailable" end
    local ok, d, name = pcall(p.load, slug)
    if not ok or type(d) ~= "table" then
      setStatus("error", "The preset could not be loaded" .. ((ok and name) and (": " .. problemText(name)) or ""))
      return false, "not-loaded"
    end
    d.name = d.name or (type(name) == "string" and name) or slug
    local done, why = ST.commit(d, "saved preset")
    if done then ST.preset = {slug = slug, name = d.name} end
    return done, why
  end

  -- Reloads the preset loaded last.
  function ST.revertPreset()
    local pr = ST.preset
    if not pr then return false end
    if pr.slug then return ST.loadPreset(pr.slug) end
    return ST.loadBuiltin(pr.builtin)
  end

  -- The local "use these rules" switch; the first time it goes on the working document becomes the draft.
  function ST.setActive(on)
    if ST.readonly() then return false end
    if on then
      local ok, d = rules("draft")
      if not (ok and type(d) == "table") then write(ST.doc(), false) end
    end
    local ok = rules("active", on and true or false)
    return ok
  end

  function ST.isActive()
    local ok, on = rules("isActive")
    return ok and on == true
  end

  ---------------------------------------------------------------- value texts

  local function seconds(ms)
    if ms < 0 then return "Inf" end
    local sec = ms / 1000
    if sec < 60 then
      if sec == math.floor(sec) then return string.format("%d s", sec) end
      return string.format("%.1f s", sec)
    end
    sec = math.floor(sec + 0.5)
    return string.format("%d:%02d", sec // 60, sec % 60)
  end
  ST.seconds = seconds

  local function unitText(v, unit)
    if type(v) ~= "number" then return tostring(v) end
    if unit == "ms" then return seconds(v) end
    if unit == "hp" then return string.format("%d hp", v) end
    if unit == "s" then return v < 0 and "Random" or string.format("%d s", v) end
    if unit == "permille" then return string.format("%g%%", v / 10) end
    if unit == "percent" then return string.format("%g%%", v) end
    return tostring(v)
  end

  -- A weapon's Delay is the number of its own team's turns it stays greyed: usable from turn Delay + 1.
  function ST.delayText(v)
    if type(v) ~= "number" or v <= 0 then return "Now" end
    return "Turn " .. (v + 1)
  end

  function ST.valueText(c, v)
    if c.kind == "teams" then
      if ST.ROSTER and ST.ROSTER.changeLabel(c.key) then return ST.ROSTER.changeValue(c.key, v) end
      if c.key == "spawns" then return v == "safe" and "On" or "Off" end
      if c.key == "slots" then return v == 32 and "32" or "16" end
      return type(v) == "number" and tostring(v) or "lobby"
    end
    if v == nil then return "-" end
    if type(v) == "boolean" then return v and "On" or "Off" end
    if c.kind == "mode" then
      local m = ST.mode(v)
      return m and m.title or tostring(v)
    elseif c.kind == "weapon" then
      if c.field == "ammo" then return v < 0 and "Inf" or (v == 0 and "Off" or tostring(v)) end
      if c.field == "delay" then return ST.delayText(v) end
      return tostring(v)
    elseif c.kind == "scheme" then
      local f = ST.field(c.key)
      -- an enum shows its option's label ("Raise water"), not the number or key behind it
      for _, o in ipairs(f and type(f.options) == "table" and f.options or {}) do
        if type(o) == "table" and (o.value == v or (o.key ~= nil and o.key == v)) and o.label and o.label ~= "" then
          return tostring(o.label)
        end
      end
      return unitText(v, f and f.unit)
    elseif c.kind == "setting" then
      local s = ST.setting(c.mod, c.key)
      -- labels is an array parallel to options (spice.json), not a map keyed by the option
      if s and type(s.labels) == "table" and type(s.options) == "table" and type(v) == "string" then
        for i, o in ipairs(s.options) do
          if o == v and s.labels[i] then return tostring(s.labels[i]) end
        end
      end
      return unitText(v, s and s.unit)
    end
    return tostring(v)
  end

  -- The name of a change: "Turn time", "Bazooka ammo", "Rounds to win".
  function ST.labelText(c)
    if c.kind == "mode" then return "Mode" end
    if c.kind == "scheme" then
      local f = ST.field(c.key)
      return f and f.label or tostring(c.key)
    elseif c.kind == "weapon" then
      local w = ST.weapon(c.key)
      local n = w and w.name or tostring(c.key)
      return c.field and (n .. " " .. c.field) or n
    elseif c.kind == "setting" then
      local s = ST.setting(c.mod, c.key)
      return s and s.label or tostring(c.key)
    elseif c.kind == "teams" then
      if c.key == "slots" then return "Worm limit" end
      local roster = ST.ROSTER and ST.ROSTER.changeLabel(c.key)
      if roster then return roster end
      local n = tostring(c.key):match("^worms%.(%d)$")
      return n and ("Team " .. n .. " worms") or "Safe spawns"
    end
    return tostring(c.key)
  end

  -- "TurnTime 30 s" (short, for toasts) and the two texts of a row.
  function ST.changeText(c)
    return ST.labelText(c) .. " " .. ST.valueText(c, c.to)
  end

  function ST.rowTexts(c)
    return ST.labelText(c), ST.valueText(c, c.from) .. " -> " .. ST.valueText(c, c.to)
  end

  -- The tab a kind of change is shown on.
  ST.TAB_OF = {mode = "rules", scheme = "rules", weapon = "weapons", setting = "mode", teams = "teams"}

  -- Keep the status line from outliving its news.
  function ST.statusLine()
    local s = ST.status
    if s and U.now() - s.at > 8000 then
      ST.status = nil
      s = nil
    end
    return s
  end
end
