-- BALL: launches. v = BasePower + MaxPower * power along the aim, power = min(1, hold / 1500 ms) in 20 ms steps, then a
-- constant acceleration (gravity, and wind where the weapon has it).
do
  local K = PHYS.K

  function BALL.accel(world, W)
    local g = W.falls == false and 0 or W.low and world.slow or world.gravity
    if W.windy then return {x = world.wind.x, y = g, z = world.wind.z} end
    return {x = 0, y = g, z = 0}
  end
  function BALL.speed(W, power) return W.basePower + W.maxPower * power end
  function BALL.hold(power) return math.floor(power * K.chargeMs + 0.5) end
  function BALL.power(holdMs) return math.min(1, math.floor(holdMs / K.step) * K.step / K.chargeMs) end

  function BALL.origin(W, pos, yaw)
    local z = W.zOff or 0
    return {x = pos.x + z * math.sin(yaw), y = pos.y + K.eye + (W.yOff or 0), z = pos.z + z * math.cos(yaw)}
  end
  function BALL.launch(W, pos, yaw, pitch, power)
    local d, s = PHYS.dir(yaw, pitch), BALL.speed(W, power)
    return BALL.origin(W, pos, yaw), {x = d.x * s, y = d.y * s, z = d.z * s}
  end

  -- When p + v t + a t^2 / 2 falls to the sea; nil when it never does.
  function BALL.seaTime(world, p, v, a) return BALL.fallTime(p, v, a, world.water - K.seaBelow) end
  function BALL.fallTime(p, v, a, h)
    local c, b, q = p.y - h, v.y, a.y / 2
    if c <= 0 then return 0 end
    if q == 0 then return b < 0 and -c / b or nil end
    local disc = b * b - 4 * q * c
    if disc < 0 then return nil end
    local t = (-b - math.sqrt(disc)) / (2 * q)
    return t > 0 and t or nil
  end

  -- The aims that send a shell of speed s from origin(yaw) through `to`: up to two {yaw, pitch, t}, the flatter first.
  function BALL.aim(world, W, pos, to, s)
    local a = BALL.accel(world, W)
    local aa = a.x * a.x + a.y * a.y + a.z * a.z
    local out = {}
    for root = -1, 1, 2 do
      local yaw = math.atan(to.x - pos.x, to.z - pos.z)
      local sol
      for _ = 1, (W.zOff or 0) ~= 0 and 3 or 1 do
        local o = BALL.origin(W, pos, yaw)
        local dx, dy, dz = to.x - o.x, to.y - o.y, to.z - o.z
        local dd = dx * dx + dy * dy + dz * dz
        local T
        if aa < 1e-16 then
          T = root < 0 and dd / (s * s) or nil
        else
          local m = dx * a.x + dy * a.y + dz * a.z + s * s
          local disc = m * m - aa * dd
          if disc >= 0 then T = 2 * (m + root * math.sqrt(disc)) / aa end
        end
        if not T or T <= 0 then sol = nil break end
        local t = math.sqrt(T)
        local ux, uy, uz = (dx / t - a.x * t / 2) / s, (dy / t - a.y * t / 2) / s, (dz / t - a.z * t / 2) / s
        yaw = math.atan(ux, uz)
        sol = {yaw = yaw, pitch = math.asin(math.max(-1, math.min(1, uy))), t = t}
      end
      if sol and sol.pitch >= W.aimMin and sol.pitch <= W.aimMax then out[#out + 1] = sol end
    end
    return out
  end
end
