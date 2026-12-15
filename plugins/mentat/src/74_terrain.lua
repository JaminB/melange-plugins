-- TERRAIN: the land from above for the phone's map (Melange docs/phone-protocol.md, "Terrain"): a grid of top surface
-- heights, one wum.game.landRay straight down per cell, over several frames. It shows what a player sees by turning the camera
-- over the map, never what is under it. Mapped only while this machine's match has a phone team.
--
--   wum.web.method     mod.mentat.terrain {map, have} -> the rows newer than `have`
--
-- A first pass maps every cell. After that Land.NewShape re-casts the cells under the change, and a slow pass goes round the
-- grid again for land that changes without that event.
do
  local K = {
    side = 168,     -- cells along the longer side (cols is a multiple of 3, so a row is whole base64)
    fast = 128,     -- rays a frame for the first pass and craters, of the 256 all mods share
    slow = 32,      -- for the going-round pass, and for everything while a computer player is thinking
    head = 100,     -- the rays start this far above the land box (girders)
    settle = 30,    -- frames between a change to the land and its re-cast
  }
  TERRAIN.K = K
  local ABC = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"

  local grid                -- {map, cols, rows, cell, x0, z0, top, base, step, h[j][i], text[j], stamp[j], rev, ready}
  local cursor              -- the next cell of the going-round pass, from 0
  local patches = {}        -- {due, i0, i1, j0, j1, i, j}
  local frame, maps, changed = 0, 0, false
  local dirty = {}          -- rows (from 1) to encode and stamp

  local function reset() grid, cursor, patches, changed, dirty = nil, 0, {}, false, {} end

  -- One row of bytes as base64.
  local function encode(row)
    local out = {}
    for i = 1, #row, 3 do
      local n = row[i] << 16 | row[i + 1] << 8 | row[i + 2]
      local a, b, c, d = (n >> 18) + 1, (n >> 12 & 63) + 1, (n >> 6 & 63) + 1, (n & 63) + 1
      out[#out + 1] = ABC:sub(a, a) .. ABC:sub(b, b) .. ABC:sub(c, c) .. ABC:sub(d, d)
    end
    return table.concat(out)
  end

  local function create()
    local m = wum.game.match and wum.game.match()
    local lo, hi = m and m.landMin, m and m.landMax
    if not (lo and hi) then return end
    local dx, dz = hi.x - lo.x, hi.z - lo.z
    local top, base = hi.y + K.head, math.floor(lo.y)
    if not (dx > 0 and dz > 0 and top > base) then return end
    local cell = math.max(dx, dz) / K.side
    local cols = math.max(3, math.min(K.side, math.ceil(math.ceil(dx / cell - 0.001) / 3) * 3))
    local rows = math.max(1, math.min(K.side, math.ceil(dz / cell - 0.001)))
    maps = maps + 1
    grid = {map = REMOTE.key(maps), cols = cols, rows = rows, cell = cell, x0 = lo.x, z0 = lo.z, top = top, base = base,
      step = (top - base) / 254, h = {}, text = {}, stamp = {}, rev = 0, ready = false}
    for j = 1, rows do
      local row = {}
      for i = 1, cols do row[i] = 0 end
      grid.h[j] = row
    end
    cursor = 0
  end

  -- The byte of cell (i, j), from 0; nil when the ray could not be cast now.
  local function cast(i, j)
    local g = grid
    local x, z = g.x0 + (i + 0.5) * g.cell, g.z0 + (j + 0.5) * g.cell
    local t, why = wum.game.landRay(x, g.top, z, x, g.base, z)
    if not t then
      if why then return nil end
      return 0
    end
    local y = g.top + t * (g.base - g.top)
    return math.max(1, math.min(255, math.floor((y - g.base) / g.step + 1.5)))
  end

  local function put(i, j, v)
    local row = grid.h[j + 1]
    if row[i + 1] == v then return false end
    row[i + 1] = v
    return true
  end

  local function commit()
    if not changed then return end
    changed = false
    grid.rev = grid.rev + 1
    for j in pairs(dirty) do grid.text[j], grid.stamp[j] = encode(grid.h[j]), grid.rev end
    dirty = {}
  end

  local function touch(j)
    dirty[j + 1], changed = true, true
  end

  -- One frame of mapping.
  function TERRAIN.step()
    frame = frame + 1
    if not (wum.game and wum.game.landRay and REMOTE.team()) then return end
    if not grid then
      create()
      if not grid then return end
    end
    local g = grid
    local budget = THINK.busy() and K.slow or K.fast

    if not g.ready then
      while budget > 0 do
        local i, j = cursor % g.cols, cursor // g.cols
        local v = cast(i, j)
        if not v then return end
        put(i, j, v)
        budget, cursor = budget - 1, cursor + 1
        if i == g.cols - 1 then                  -- a row at a time: encoding them all at once is too much for one call
          g.text[j + 1], g.stamp[j + 1] = encode(g.h[j + 1]), 1
          if j == g.rows - 1 then
            g.rev, g.ready, cursor = 1, true, 0
            U.log("info", string.format("terrain: %d x %d cells of %.0f units mapped", g.cols, g.rows, g.cell))
          end
          return                                 -- one row's encoding a frame at most
        end
      end
      return
    end

    local p = patches[1]
    if p and frame >= p.due then
      while budget > 0 do
        local v = cast(p.i, p.j)
        if not v then break end
        if put(p.i, p.j, v) then touch(p.j) end
        budget = budget - 1
        p.i = p.i + 1
        if p.i > p.i1 then p.i, p.j = p.i0, p.j + 1 end
        if p.j > p.j1 then
          table.remove(patches, 1)
          commit()
          break
        end
      end
      return
    end

    for _ = 1, K.slow do
      local i, j = cursor % g.cols, cursor // g.cols
      local v = cast(i, j)
      if not v then break end
      if put(i, j, v) then touch(j) end
      cursor = (cursor + 1) % (g.cols * g.rows)
      if i == g.cols - 1 then commit() end
    end
  end

  local function newShape(e)
    local g, p, r = grid, e and e.pos, e and tonumber(e.radius)
    if not (g and p and r and r > 0) then return end
    local x, z = tonumber(p[1] or p.x), tonumber(p[3] or p.z)
    if not (x and z) then return end
    r = r + g.cell
    local i0, i1 = math.floor((x - r - g.x0) / g.cell), math.floor((x + r - g.x0) / g.cell)
    local j0, j1 = math.floor((z - r - g.z0) / g.cell), math.floor((z + r - g.z0) / g.cell)
    i0, i1 = math.max(0, i0), math.min(g.cols - 1, i1)
    j0, j1 = math.max(0, j0), math.min(g.rows - 1, j1)
    if i0 > i1 or j0 > j1 then return end
    if #patches >= 32 then table.remove(patches, 1) end      -- the going-round pass finds what is dropped
    patches[#patches + 1] = {due = frame + K.settle, i0 = i0, i1 = i1, j0 = j0, j1 = j1, i = i0, j = j0}
  end

  function TERRAIN.read(p)
    local g = grid
    if not (g and g.ready) then return {ready = false} end
    local out = {ready = true, map = g.map, rev = g.rev, cols = g.cols, rows = g.rows, cell = g.cell, x0 = g.x0, z0 = g.z0,
      base = g.base, step = g.step}
    local have = type(p) == "table" and p.map == g.map and tonumber(p.have) or 0
    local first, last
    for j = 1, g.rows do
      if g.stamp[j] > have then
        first, last = first or j, j
      end
    end
    if first then out.from, out.data = first - 1, table.concat(g.text, "", first, last) end
    return out
  end

  U.on("melange.frame", TERRAIN.step)
  U.on("Land.NewShape", newShape)
  U.on("melange.match.start", reset)
  U.on("melange.match.end", reset)
  reset()

  if wum.web and wum.web.method then
    local ok, err = pcall(wum.web.method, "terrain", TERRAIN.read)
    if not ok then U.log("warn", "terrain: no phone method: " .. tostring(err)) end
  end
end
