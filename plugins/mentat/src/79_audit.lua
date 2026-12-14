-- AUDIT: the honesty audit's runtime half (DESIGN 3.6.5). A test run ([Testing] Enabled=1) may count every wum.* call this mod makes
-- and every refusal a call got (a second result that is a text: "not-allied", "not-local", "unavailable"...). tools/audit_census.py
-- checks the census against tools/wum_allowlist.json: a name not on it, or a refusal of a read of hidden information, fails the audit.
-- Nothing here runs outside a test, and wrapping changes no result.
--   MENTAT_TEST.census{on = true}   wrap the functions of wum.* (once) and count from now on; {reset = true} starts the counts over
--   MENTAT_TEST.census()            -> {calls = {name = n}, refused = {"name why" = n}}
do
  local calls, refused, wrapped = {}, {}, false

  local function wrap(path, f)
    return function(...)
      calls[path] = (calls[path] or 0) + 1
      local r = table.pack(f(...))
      if r[1] == nil and type(r[2]) == "string" then
        local k = path .. " " .. r[2]
        refused[k] = (refused[k] or 0) + 1
      end
      return table.unpack(r, 1, r.n)
    end
  end

  -- The mod reads wum as a global each time, so a proxy put in its place sees every call: a table or userdata under it is wrapped as it is
  -- reached, a function as it is taken. (Replacing the functions inside wum does not work: its namespaces are not plain tables.)
  local function proxy(path, target)
    return setmetatable({}, {
      __index = function(_, k)
        local v = target[k]
        local p = path .. "." .. tostring(k)
        local ty = type(v)
        if ty == "function" then return wrap(p, v) end
        if (ty == "table" or ty == "userdata") and k ~= "_mentatTest" then return proxy(p, v) end
        return v
      end,
      __newindex = function(_, k, v) target[k] = v end,
      __pairs = function() return pairs(target) end,
    })
  end

  MENTAT_TEST = MENTAT_TEST or {}
  function MENTAT_TEST.census(t)
    if not U.testing() then return nil end
    if t and t.on and not wrapped then
      wrapped = true
      wum = proxy("wum", wum)
    end
    if t and t.reset then calls, refused = {}, {} end
    return {calls = calls, refused = refused, wrapped = wrapped}
  end
end
