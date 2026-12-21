-- saved matches (84_presets): the preset files of Documents\Melange\rules\presets (or [Rules] Dir): save, load, rename, copy,
-- delete, and take one from the clipboard (melange-rules-1 JSON, validated, the errors listed by path). All of it goes through
-- wum.rules.presets, so the same files serve the MCP and Ask Claude, and older versions still read them. Who was in a saved
-- match and its map are Landsraad's own record beside the file (89_play). Choose a match (93_match) draws the list.
do
  local PRE = {}
  ST.PRESETS = PRE

  local CONFIRM_MS, REFRESH_MS, MAX_DOC = 5000, 3000, 24 * 1024
  local DEFAULT_DIR = "Documents\\Melange\\rules\\presets"

  local confirm = {}                -- "save" | "del:<slug>" | "as:<name>" -> U.now() of the first click
  local listCache, listAt = nil, -1e9
  local armed = false               -- "Paste one from a friend" was pressed: the next paste is a match
  PRE.message = nil                 -- {kind = "ok"|"error"|"info", text, lines = {...}}

  local function api() return wum.rules and wum.rules.presets end

  local function say(kind, text, lines)
    PRE.message = {kind = kind, text = U.trim(text, 200), lines = lines, at = U.now()}
  end

  local CODES = {
    exists = "There is a saved match with that name already.",
    full = "There are 200 saved matches, the most the folder holds.",
    ["bad-name"] = "Use letters or digits in the name (80 characters at most).",
    ["not-found"] = "That saved match is gone.",
    io = "The folder of saved matches could not be written.",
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

  -- The document a saved match's file holds now, or nil.
  local function fileOf(slug)
    local a = api()
    local ok, d = pcall(a and a.load or error, slug)
    return ok and type(d) == "table" and d or nil
  end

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
  -- players: false leaves the computer players and sides out of the file and keeps no record of the people; nil and true keep
  -- both (people and map only offline: a lobby's are the lobby's).
  function PRE.saveAs(name, overwrite, players)
    name = U.trim(name, 80)
    local a = api()
    if name == "" then return fail("Not saved", "bad-name") end
    if not a or type(a.save) ~= "function" then return fail("Not saved", "io") end
    local view = ST.view()
    if not view then return fail("Not saved", "invalid") end
    local d = U.copy(view)
    d.name = name
    if players == false and type(d.teams) == "table" then
      d.teams.ai, d.teams.sides, d.teams.max, d.teams.takeover = nil, nil, nil, nil
      if d.teams.slots and not ST.TEAMS.wantSlots(d.teams.worms, nil) then d.teams.slots = nil end
    end
    local ok, done, slug, problems = pcall(a.save, name, d, overwrite == true)
    PRE.invalidate()
    if not ok then
      say("error", "Not saved: " .. tostring(done))
      return false, "error"
    end
    if done ~= true then return fail("Not saved", slug, problems) end
    if not ST.readonly() then ST.preset = {slug = slug, name = name} end
    local people = players ~= false and not LOBBY.inLobby() and ST.PLAY.people() or nil
    if people then people.text, people.version = ST.PLAY.who(d, people), ST.version() end
    ST.PLAY.savePeople(slug, people, fileOf(slug))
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
    local ok, why, file = ST.loadPreset(slug)
    if ok then ST.PLAY.takePeople(slug, file) end
    if ok then say("ok", "Ready to play:  " .. tostring(ST.preset and ST.preset.name or slug) .. ".") end
    return ok, why
  end

  function PRE.rename(slug, newName)
    newName = U.trim(newName, 80)
    local a = api()
    local people = ST.PLAY.savedPeople(slug, fileOf(slug))
    if not a or type(a.rename) ~= "function" then return fail("Not renamed", "io") end
    local ok, done, slug2 = pcall(a.rename, slug, newName)
    PRE.invalidate()
    if not ok then
      say("error", "Not renamed: " .. tostring(done))
      return false, "error"
    end
    if done ~= true then return fail("Not renamed", slug2) end
    if ST.preset and ST.preset.slug == slug then ST.preset = {slug = slug2, name = newName} end
    if slug2 ~= slug then
      ST.PLAY.savePeople(slug2, people, fileOf(slug2))
      ST.PLAY.savePeople(slug, nil)
    end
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
    local people = ST.PLAY.savedPeople(slug, d)
    for i = 1, 30 do
      local try = U.trim(name .. (i == 1 and " copy" or (" copy " .. i)), 80)
      d.name = try
      local ok2, done, s2, problems = pcall(a.save, try, d, false)
      if ok2 and done == true then
        PRE.invalidate()
        ST.PLAY.savePeople(s2, people, fileOf(s2))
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
    ST.PLAY.savePeople(slug, nil)
    say("ok", "Deleted \"" .. tostring(p and p.name or slug) .. "\".")
    return true
  end

  -- Takes pasted text as a preset: validated first (errors listed by path), then saved under its own name (or
  -- "Pasted match"), made unique when that name is taken. Returns true, slug | false, "invalid".
  function PRE.paste(text)
    text = type(text) == "string" and text:gsub("^\239\187\191", ""):match("^%s*(.-)%s*$") or ""
    armed = false
    if text == "" then
      say("error", "The clipboard holds no text.")
      return false, "empty"
    end
    if #text > MAX_DOC then
      say("error", "That is more than 24 KB: it is not a saved match.")
      return false, "too-big"
    end
    local ok, valid, problems = ST.call("validate", text)
    if not ok then
      say("error", "Could not check what you pasted: " .. tostring(valid))
      return false, "error"
    end
    if valid ~= true then
      local lines = problemLines(problems)
      if #lines == 0 then lines[1] = "format: not a melange-rules-1 document" end
      say("error", "That is not a match Landsraad can read (" .. #lines .. (#lines == 1 and " problem" or " problems") .. ")", lines)
      return false, "invalid"
    end
    local a = api()
    if not a or type(a.save) ~= "function" then return fail("Not saved", "io") end
    local name = U.trim(text:match('"name"%s*:%s*"([^"]*)"') or "", 80)
    if name == "" then name = "Pasted match" end
    for i = 1, 30 do
      local try = i == 1 and name or U.trim(name .. " " .. i, 80)
      local ok2, done, slug, perr = pcall(a.save, try, text, false)
      if ok2 and done == true then
        PRE.invalidate()
        ST.PLAY.savePeople(slug, nil)      -- a match of that name that was deleted by hand had people of its own
        say("ok", "Saved as \"" .. try .. "\".")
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
    if SHELL.isOpen() and SHELL.tab == "match" and not SHELL.modal() then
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

  function PRE.date(t)
    t = U.num(t)
    if not t or t <= 0 then return "" end
    local ok, s = pcall(os.date, "%d %b", math.floor(t))
    return ok and s or ""
  end

  function PRE.visible(q)
    local out = {}
    for _, p in ipairs(PRE.list()) do
      if SHELL.matches(q, p.name, p.slug, ST.matchName({mode = p.mode}), p.mode) then out[#out + 1] = p end
    end
    return out
  end
  -- What a saved match is: who is in it in words (nil: rules only), its name with the version, and how many rules it changes.
  -- Read from the file once, until it changes.
  local aboutBy = {}
  function PRE.about(p)
    local hit = aboutBy[p.slug]
    if not hit or hit.at ~= p.modified or hit.name0 ~= p.name then
      local d = fileOf(p.slug) or {mode = p.mode}
      hit = {at = p.modified, name0 = p.name, who = ST.PLAY.who(d), name = ST.matchName(d), n = select(2, ST.ruleChanges(d)), doc = d}
      aboutBy[p.slug] = hit
    end
    local ppl = ST.PLAY.savedPeople(p.slug, hit.doc)
    return ppl and ppl.text or hit.who, hit.name, hit.n
  end
  PRE.confirmed, PRE.asking, PRE.find = confirmed, pending, find
  function PRE.askAgain(key) confirm[key] = U.now() end
end
