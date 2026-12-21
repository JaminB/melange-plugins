-- WORLD: everything one decision is made from, read once at its start: PHYS.world() plus the sides, the team's own
-- inventory, what lies on the map, the live facts of plugins and the routes. The planner reads nothing else but the land.
--
--   me, team, side     the worm that plays, its team and alliance
--   enemies, allies    the other living worms by side (its own team's are allies), in slot order
--   human              team -> whether a person plays it (an AI team of the roster reads as ai: WORLD.human)
--   left               team -> living worms; sideLeft: alliance -> living worms
--   ammo               weapon name -> count, as the team's panel shows (-1 = unlimited)
--   crates             {pos, kind = "weapon" | "health" | "utility" | "crate"}: what their models show, never the contents
--   turnMs             what is left of the turn
--   line, clock        Sandtide's line height, and this team's own clock in ms, when that mode plays
--   nav                NAV.graph, or nil while it is being built
do
  -- Whether a person plays a team. mentat-exec may replace it.
  function WORLD.human(t) return not t.ai end

  local function crateKind(e)
    local s = (tostring(e.type) .. " " .. tostring(e.label)):lower()
    return s:find("health") and "health" or s:find("util") and "utility" or s:find("weapon") and "weapon" or "crate"
  end

  -- Reads the world for the worm whose turn it is. nil and why when there is none.
  function WORLD.capture()
    local G = wum.game
    local w, why = PHYS.world()
    if not w then return nil, why end
    local slot = G.activeWorm()
    local me = slot and PHYS.worm(w, slot)
    if not me then return nil, "no active worm" end
    local m = G.match()
    w.turnMs = m.turnMsLeft or 0
    w.ammo = G.ammo and G.ammo(me.team) or {}
    w.crates = {}
    for _, e in ipairs(G.entities and G.entities("crate") or {}) do
      if e.pos then w.crates[#w.crates + 1] = {pos = PHYS.v(e.pos.x, e.pos.y, e.pos.z), kind = crateKind(e)} end
    end
    w.human = {}
    for _, t in ipairs(G.teams() or {}) do w.human[t.slot] = WORLD.human(t) end
    local line, clock = KNOW.fact("sandtide.line"), KNOW.fact("sandtide.clock")
    w.line = type(line) == "table" and tonumber(line.y) or nil
    w.clock = type(clock) == "table" and type(clock.ms) == "table" and tonumber(clock.ms["t" .. me.team]) or nil
    w.nav = NAV.graph
    return WORLD.finish(w, slot)
  end

  -- The fields that follow from the others; also what makes a recorded snapshot a world (tests).
  function WORLD.finish(w, slot)
    table.sort(w.worms, function(a, b) return a.slot < b.slot end)
    local me = PHYS.worm(w, slot)
    w.me, w.team, w.side = me, me.team, me.side
    w.enemies, w.allies, w.left, w.sideLeft = {}, {}, {}, {}
    for _, r in ipairs(w.worms) do
      w.left[r.team] = (w.left[r.team] or 0) + 1
      w.sideLeft[r.side] = (w.sideLeft[r.side] or 0) + 1
      if r.side ~= me.side then
        w.enemies[#w.enemies + 1] = r
      elseif r ~= me then
        w.allies[#w.allies + 1] = r
      end
    end
    return w
  end
end
