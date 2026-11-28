-- Shared test harness: loads the generated client chunk into the mock and gives check/finish helpers.
--   local T = require("t")
--   local wum, mock, ns = T.boot()
--   T.check(cond, "what")
--   ... T.finish()   -- exits non-zero when anything failed
local MW = require("mock_wum")

local T = {fails = 0, count = 0}

function T.check(cond, what)
  T.count = T.count + 1
  if not cond then
    T.fails = T.fails + 1
    io.stderr:write("  FAIL: " .. what .. "\n")
  end
end

-- Boots CHOAM in a fresh mock. opts as MW.new, plus opts.config = {key = value} and opts.storage (a storage table
-- from an earlier mock: a restart).
function T.boot(opts)
  opts = opts or {}
  local wum, mock = MW.new(opts)
  wum._choamTest = {}
  for k, v in pairs(opts.config or {}) do mock.configValues[k] = v end
  if opts.storage then mock.storageData = opts.storage end
  local env, ok, err = MW.load("mod/client/init.lua", wum)
  T.check(ok, "init.lua runs: " .. tostring(err))
  return wum, mock, wum._choamTest.ns, env
end

-- Loads the macro/news/SEC fixtures. FRED answers one series per request (a mixed-frequency request returns a ZIP), so the
-- all-series CSV fixture is projected onto the requested id.
function T.loadMacro(mock)
  mock.net.loadFixtures("tools/tests/fixtures/macro")
  for _, f in ipairs(mock.net.fixtures) do
    if f.source == "fred-graph" and type(f.data) == "table" then
      local full = f.data
      f.data = function(req)
        local id = req.query and req.query.id
        local col
        for i, h in ipairs(full.header) do
          if h == id then col = i end
        end
        if not col then return nil end
        local rows = {}
        for _, r in ipairs(full.rows) do
          rows[#rows + 1] = {r[1], r[col]}
        end
        return {header = {full.header[1], id}, rows = rows}
      end
    end
  end
end

function T.finish(name)
  if T.fails > 0 then
    io.stderr:write(string.format("%d of %d checks failed\n", T.fails, T.count))
    os.exit(1)
  end
  print(string.format("%s: %d checks", name or "test", T.count))
end

-- Deep equality for plain data.
function T.eq(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do if not T.eq(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

function T.contains(list, v)
  for _, x in ipairs(list or {}) do if x == v then return true end end
  return false
end

-- True when the table (recursively) holds only strings, numbers, booleans and tables.
function T.plain(v, seen)
  seen = seen or {}
  local t = type(v)
  if t == "function" or t == "userdata" or t == "thread" then return false end
  if t ~= "table" then return true end
  if seen[v] then return false end
  seen[v] = true
  for k, x in pairs(v) do
    if not T.plain(k, seen) or not T.plain(x, seen) then return false end
  end
  seen[v] = nil
  return true
end

return T
