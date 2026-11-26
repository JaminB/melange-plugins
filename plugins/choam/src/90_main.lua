-- main: wires the pieces together. The terminal itself arrives with the shell fragment; the scaffold only loads, reads
-- its settings, registers the open hotkey and answers CHOAM.parse.
do
  U.on("hotkey", function(name)
    if name == "open" then U.dlog("open hotkey pressed (the terminal is not built yet)") end
  end)

  if wum.net then
    U.log("info", "CHOAM " .. VERSION .. " started; network feeds available")
  else
    U.log("info", "CHOAM " .. VERSION .. " started; this Melange has no wum.net, so data panels stay empty")
  end
end
