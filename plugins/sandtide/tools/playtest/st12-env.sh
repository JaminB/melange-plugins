PT=C:/Users/Jamin/Desktop/melange-wt-playtest/tools/playtest/pt.mjs
BUILD=C:/Users/Jamin/Desktop/melange-wt-m21-t8-offline-gt/dist-va-t8off
S=C:/Users/Jamin/AppData/Local/Temp/claude/s/343997517918/scratchpad/st12
EV=$S/ev; TESTENV=C:/Users/Jamin/Desktop/WUMFix/testenv
PROBE=C:/Users/Jamin/Desktop/melange-private-mentat-harness/testmods/va-probe
SPAWNS=C:/Users/Jamin/Desktop/melange-private-wt-lw/testmods/va-spawns
STEAMMODS="C:/Program Files (x86)/Steam/steamapps/common/WormsXHD/Mods"
pt() { node $PT "$@" 2>>$EV/pt-stderr.log | tail -1; }
j() { node -e "const s=require('fs').readFileSync(0,'utf8').trim().split('\n').pop();const j=JSON.parse(s);const v=eval(process.argv[1]);console.log(typeof v==='object'?JSON.stringify(v):v)" "$1"; }
stopgame() { powershell -NoProfile -ExecutionPolicy Bypass -File $S/stop.ps1 $1; }
