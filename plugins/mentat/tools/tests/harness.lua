-- Shared helpers: loading the plugin and counting checks.
local MW = require("mock_wum")
local H = {fails = 0, MW = MW}

function H.check(cond, what)
  if not cond then
    H.fails = H.fails + 1
    io.stderr:write("FAIL: " .. what .. "\n")
  end
end

-- setup(wum, mock) runs before the client does. Returns wum, mock and the namespaces.
function H.load(setup)
  local wum, mock = MW.new()
  if setup then setup(wum, mock) end
  local env, ok, err = MW.load("mod/client/init.lua", wum)
  mock.env = env
  H.check(ok, "init.lua runs: " .. tostring(err))
  return wum, mock, wum._mentatTest.ns
end

function H.finish(name)
  if H.fails > 0 then os.exit(1) end
  print(name .. ": all checks passed")
end

return H
