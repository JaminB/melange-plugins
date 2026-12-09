local seen = {}
ST12 = {seen = seen}
wum.events.on("melange.note", function(e)
  seen[#seen + 1] = e.mod .. " " .. e.seq .. " " .. e.key .. " " .. (e.value and wum.json.encode(e.value) or "nil")
end)
function ST12.reg()
  local o = {}
  for _, m in ipairs(wum.rules.registry().mods) do
    if m.id == "sandtide" then o[#o + 1] = m.id .. " " .. m.version .. " " .. tostring(wum.json.encode(m.ai)) end
  end
  return table.concat(o, "\n")
end
function ST12.count() return #seen end
function ST12.all() return table.concat(seen, "\n") .. "\nKEPT " .. wum.json.encode(wum.game.notes()) end
function ST12.tail(n) local o = {} for i = math.max(1, #seen - n + 1), #seen do o[#o + 1] = seen[i] end return table.concat(o, "\n") end
function ST12.al()
  local o = {}
  for _, t in ipairs(wum.game.teams()) do o[#o + 1] = t.slot .. ":" .. tostring(t.alliance) end
  return table.concat(o, " ")
end
