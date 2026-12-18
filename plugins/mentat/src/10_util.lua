do
  -- Log with a level: U.log("info", ...). Unknown levels fall back to info.
  function U.log(level, ...)
    local f = wum.log[level] or wum.log.info
    f("[mentat]", ...)
  end

  -- U.guard(name, fn) -> a wrapper that runs fn under pcall, so an error of ours is logged and never becomes one of the
  -- 3 faults after which Melange disables the callback for the session. Every callback given to wum.* goes through it.
  function U.guard(name, fn)
    local last
    return function(...)
      local r = table.pack(pcall(fn, ...))
      if r[1] then return table.unpack(r, 2, r.n) end
      local err = tostring(r[2])
      if err ~= last then
        last = err
        U.log("error", name, err)
      end
    end
  end

  -- Whether this is a test run ([Testing] Enabled=1). Mentat's test switches do nothing outside one.
  function U.testing() return type(wum.testing) == "function" and wum.testing() == true end

  -- Subscribes under U.guard.
  function U.on(name, fn)
    if wum.events then return wum.events.on(name, U.guard(name, fn)) end
  end
end
