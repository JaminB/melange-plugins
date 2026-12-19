-- Shared helpers of the ST, LOBBY and SHELL tests: loading the plugin, finding drawn text and regions, clicking a
-- region by id.
local MW = require("mock_wum")
local H = {fails = 0}

function H.check(cond, what)
  if not cond then
    H.fails = H.fails + 1
    io.stderr:write("  FAIL: " .. what .. "\n")
  end
end

function H.load(setup)
  local wum, mock = MW.new()
  wum._landsraadTest = {}
  if setup then setup(wum, mock) end
  local _, ok, err = MW.load("mod/client/init.lua", wum)
  H.check(ok, "init.lua runs: " .. tostring(err))
  mock.cursorSource = "frontend"
  mock.cursorPos = {5, 5}
  mock.frame()
  return wum, mock, wum._landsraadTest.ns
end

function H.noErrors(mock, what)
  local e = mock.logsOf("error")
  H.check(#e == 0, what .. ": no errors" .. (e[1] and (" (" .. tostring(e[1]) .. ")") or ""))
end

-- the text drawn in the last frame that contains `needle` (plain), or nil
function H.drawn(mock, needle)
  for _, c in ipairs(mock.drawOf("hudText")) do
    if type(c.args[3]) == "string" and c.args[3]:find(needle, 1, true) then return c.args[3] end
  end
  return nil
end

function H.region(mock, id)
  for _, r in ipairs(mock.regions()) do
    if r.id == id then return r end
  end
end

-- Clicks the centre of a region of the last frame, then draws a frame. false when the region is not there.
function H.press(mock, id)
  local r = H.region(mock, id)
  if not r then return false end
  mock.click((r.x0 + r.x1) / 2, (r.y0 + r.y1) / 2)
  mock.frame()
  return true
end

-- "home.r3.yes" (the third row of the line-up, as the tests count) -> the id its control has: that goes by the team.
function H.rowId(ns, id)
  return (id:gsub("^home%.r(%d+)", function(i)
    local e = ns.SHELL.homePage.rows(ns.ST.view())[tonumber(i)]
    return e and e.key or ("home.r" .. i)
  end))
end

function H.finish(name)
  if H.fails > 0 then
    io.stderr:write(H.fails .. " check(s) failed\n")
    os.exit(1)
  end
  print(name .. ": all checks passed")
end

return H
