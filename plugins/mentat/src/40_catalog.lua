-- catalog: Mentat's aiCatalog as core's rules registry holds it, checked against the tables in this file.
do
  -- Mentat's entry of wum.rules.registry().ai, or nil (the registry is not built yet, or an older core).
  function CATALOG.find()
    local ok, reg = pcall(wum.rules.registry)
    if not ok or type(reg) ~= "table" then return nil end
    for _, c in ipairs(type(reg.ai) == "table" and reg.ai or {}) do
      if c.mod == "mentat" then return c, reg.teams or {} end
    end
    return nil
  end

  -- Every level needs a table and every persona a style (or is one of the plain two). A list of problems.
  function CATALOG.check(c)
    local out, seen = {}, {}
    for _, l in ipairs(c.levels) do
      if not LEVELS.get(l.level) then out[#out + 1] = "level " .. tostring(l.level) .. " has no table" end
    end
    for _, p in ipairs(c.personas) do
      seen[p.id] = true
      if not PERSONAS.PLAIN[p.id] and not PERSONAS.style(p.id) then out[#out + 1] = "persona " .. p.id .. " has no style" end
    end
    for id in pairs(PERSONAS.data or {}) do
      if not seen[id] then out[#out + 1] = "style " .. id .. " is not in the catalogue" end
    end
    table.sort(out)
    return out
  end
end
