-- config: the spice.json settings, polled every 0.5 s, and the hotkey that opens the panel.
do
  -- The settings of spice.json with their defaults and limits, so a hand-edited Melange.ini with a value out of range
  -- or an option that no longer exists reads as the default instead of breaking a fragment.
  local DEFS = {
    keyOpen = {"enum", "F8", {"F8", "Ctrl+Shift+L", "Alt+L"}},
    uiScale = {"int", 100, 80, 130},
    confirmDelete = {"bool", true},
    peerToast = {"bool", true},
    aiApply = {"enum", "confirm", {"confirm", "direct"}},
  }
  CFG.DEFS = DEFS
  -- The labels of spice.json: the Mode tab's "Your settings" shows them (the registry lists a plugin's player
  -- settings by key only).
  CFG.LABELS = {keyOpen = "Open the rules panel", uiScale = "Panel size (%)", confirmDelete = "Ask before deleting a preset",
    peerToast = "Tell me when the host changes the rules", aiApply = "Apply Claude's proposed rules"}
  local KEYS = {}
  for k in pairs(DEFS) do KEYS[#KEYS + 1] = k end
  table.sort(KEYS)

  local function sanitize(key, v)
    local d = DEFS[key]
    if not d then return v end
    if d[1] == "int" then
      v = U.num(v)
      if not v then return d[2] end
      return math.floor(U.clamp(v, d[3], d[4]))
    elseif d[1] == "bool" then
      if type(v) ~= "boolean" then return d[2] end
      return v
    end
    for _, o in ipairs(d[3]) do
      if o == v then return v end
    end
    return d[2]
  end
  CFG.sanitize = sanitize

  local values = {}

  local function read(key)
    local ok, v = pcall(wum.config.get, key)
    if not ok then v = nil end
    return sanitize(key, v)
  end

  function CFG.get(key)
    local v = values[key]
    if v == nil then
      v = read(key)
      values[key] = v
    end
    return v
  end

  -- The open hotkey: the chosen key, else the default, else any other option (a key another mod took raises).
  local handle, wanted, active

  local function register()
    local key = CFG.get("keyOpen")
    if wanted == key then return end
    wanted = key
    if handle then pcall(wum.ui.remove, handle) end
    handle, active = nil, nil
    local d = DEFS.keyOpen
    local tries = {key, d[2]}
    for _, o in ipairs(d[3]) do tries[#tries + 1] = o end
    local fire = U.guard("hotkey.open", function() U.emit("hotkey", "open") end)
    for _, k in ipairs(tries) do
      local ok, h = pcall(wum.ui.hotkey, k, fire)
      if ok then
        handle, active = h, k
        if k ~= key then U.log("warn", "hotkey", key, "is not available; using", k) end
        return
      end
    end
    U.log("warn", "no hotkey could be registered for the panel")
  end

  -- The key actually registered (it can differ from the setting after a fallback), or nil.
  function CFG.hotkeyKey() return active end

  function CFG.poll()
    for _, key in ipairs(KEYS) do
      local v = read(key)
      if values[key] ~= v then
        local had = values[key] ~= nil
        values[key] = v
        if had then U.emit("cfg.changed", key, v) end
      end
    end
    register()
  end

  CFG.poll()
  wum.timers.every(0.5, U.guard("config", CFG.poll))
end
