-- THINK: runs a decision over the frames. mentat-exec starts one at the turn's start, and ends its paced wait when the sampled
-- think time has passed AND the job is done.
--
--   THINK.want = true       this machine plays an AI team in this match: the routes are prepared from its start
--   THINK.start(o) -> job   o: PLAN.decide's; the world is read now. nil, why: there is no turn to plan. o.run(world, o): another
--                           search in the decision's place (the phone's); job.plan is what it returns, nil after an error
--   job.plan                the plan, once job.done; job.ms: the sim time it took
--   THINK.waited(job, thinkMs) -> overrun ms     logs the turn's line; call it when the wait ends
--   THINK.cancel()          the turn is over
do
  local job

  local function ms() return wum.game.tick() * 20 end     -- sim time

  function THINK.start(o)
    local world, why = WORLD.capture()
    if not world then return nil, why end
    if not THINK.listed then
      THINK.listed = true
      local none = FAMILY.unregistered()
      if #none > 0 then U.log("info", string.format("no family plays %d panel items yet: %s", #none, table.concat(none, " "))) end
    end
    job = {o = o, world = world, t0 = ms(), frames = 0, co = coroutine.create(function() return (o.run or PLAN.decide)(world, o) end)}
    return job
  end

  function THINK.cancel() job = nil end
  function THINK.busy() return job ~= nil end

  -- One slice of the search; i: which of the frame's.
  function THINK.step(i)
    local j = job
    if not j then
      if THINK.want and i == 1 then NAV.step() end
      return
    end
    if i == 1 then
      j.frames = j.frames + 1
      collectgarbage("step", 400)      -- a search leaves a lot behind, and a mod's memory is limited
    end
    local ok, r = coroutine.resume(j.co)
    if coroutine.status(j.co) ~= "dead" then return end
    if not ok then
      U.log("error", "plan", tostring(r))
      r = not j.o.run and {kind = (j.world.ammo.kUtilitySkipGo or 0) ~= 0 and "skip" or "pass", score = 0, level = j.o.level, seed = j.o.seed,
        work = j.world.work, why = "error"} or nil
    end
    j.plan, j.done, j.ms = r, true, ms() - j.t0
    j.co, j.world, job = nil, nil, nil
    if not j.o.run then U.log("info", "plan: " .. PLAN.text(r)) end
  end

  function THINK.waited(j, thinkMs)
    local over = math.max(0, (j.ms or ms() - j.t0) - thinkMs)
    U.log("info", string.format("turn: level %d, think %.0f ms, planned in %s ms and %d frames, work %s, overrun %.0f ms", j.o.level,
      thinkMs, tostring(j.ms), j.frames, tostring(j.plan and j.plan.work), over))
    return over
  end

  -- Several handlers, because each call has an instruction budget of its own.
  THINK.SLICES = 5
  for i = 1, THINK.SLICES do
    U.on("melange.frame", function() THINK.step(i) end)
  end
  local function reset() job, THINK.listed = nil, nil end
  U.on("melange.match.start", reset)
  U.on("melange.match.end", reset)
end
