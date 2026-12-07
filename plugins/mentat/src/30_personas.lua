-- personas: the format of client/personas.lua, and a persona's style.
do
  PERSONAS.AXES = {"aggression", "caution", "patience", "melee", "novelty", "cruelty", "showmanship", "loyalty", "greed",
    "vengeance"}
  -- In the catalogue without a style of their own.
  PERSONAS.PLAIN = {random = true, neutral = true}

  function PERSONAS.check(data)
    local out, axis = {}, {}
    if type(data) ~= "table" then return {"personas: a table is needed"} end
    for _, a in ipairs(PERSONAS.AXES) do axis[a] = true end
    for id, style in pairs(data) do
      local name = "persona " .. tostring(id)
      if PERSONAS.PLAIN[id] then out[#out + 1] = name .. ": has no style" end
      if type(style) ~= "table" then
        out[#out + 1] = name .. ": a table is needed"
      else
        for _, a in ipairs(PERSONAS.AXES) do
          local v = style[a]
          if type(v) ~= "number" or not (v >= 0 and v <= 1) then out[#out + 1] = name .. "." .. a .. ": 0 to 1 is needed" end
        end
        for a in pairs(style) do
          if not axis[a] then out[#out + 1] = name .. "." .. tostring(a) .. ": unknown key" end
        end
      end
    end
    table.sort(out)
    return out
  end

  function PERSONAS.load(data)
    local out = PERSONAS.check(data)
    if #out > 0 then return false, out end
    PERSONAS.data = data
    return true, out
  end

  -- The style of a persona id; nil (no persona terms) for "neutral", an unresolved "random" and unknown ids.
  function PERSONAS.style(id) return PERSONAS.data and PERSONAS.data[id] end
end
