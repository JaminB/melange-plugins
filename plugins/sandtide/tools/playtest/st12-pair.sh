. C:/Users/Jamin/AppData/Local/Temp/claude/s/343997517918/scratchpad/st12/env.sh
P=$EV/pair; mkdir -p $P
for i in $(seq 1 100); do pt lease --pair --agent sandtide-12 --purpose "sandtide-12: LocalNet pair, Sandtide 1.2.0 notes and desync" --guards on,matchStarted,allowKills,allowWater --max-minutes 50 --wait 3600 --timeout 540 > $P/lease.json; grep -q '"ok":true' $P/lease.json && break; echo "lease wait $i"; done
grep -q '"ok":true' $P/lease.json || { echo LEASE-BUSY; exit 3; }
L=$(j 'j.lease.id' < $P/lease.json); set -- $(j 'j.lease.insts.join(" ")' < $P/lease.json); X=$1; Y=$2; echo "$L $X $Y" | tee $P/cur
pt deploy --lease $L --build $BUILD --mods sandtide=$S/stage/sandtide-12,kindjal="$STEAMMODS/kindjal",foldspace="$STEAMMODS/foldspace",va-probe=$PROBE,st12-watch=$S/stage/st12-watch --only sandtide,kindjal,foldspace,va-probe,st12-watch --ini Wormsign.Record=0 --ini LocalNet.PeerTimeoutMs=60000 --ini Rules.Dir=Melange/rules-st12 > $P/deploy.json; head -c 200 $P/deploy.json; echo
pt launch --lease $L --inst $X --ready-sec 420 > $P/launchX.json &
pt launch --lease $L --inst $Y --ready-sec 420 > $P/launchY.json &
wait
head -c 150 $P/launchX.json; echo
for n in $(seq 1 30); do pt rpc --lease $L --inst $X rules.set "$(cat $S/rulesnet.json)" > $P/rules.json; grep -q '"ok":true,"rev"\|"hash16"' $P/rules.json && break; sleep 3; done; head -c 200 $P/rules.json; echo
pt verb --lease $L --inst $X "rules.local on" > /dev/null
pt flow localnet --lease $L --launched --budget 400 --timeout 540 > $P/localnet.json; head -c 500 $P/localnet.json; echo
if grep -q 'AbortGame' $TESTENV/$X/Melange/Melange.log; then echo ABORTED; fi
for n in $(seq 1 100); do
  for I in $X $Y; do pt lua --lease $L --inst $I --mod st12-watch 'return ST12.all()' > $P/notes-$I.json; done
  c=$(grep -c "sandtide: turn start" $TESTENV/$X/Melange/Melange.log); [ "$c" -ge 6 ] && break
  grep -q 'AbortGame' $TESTENV/$X/Melange/Melange.log && { echo ABORTED-MID; break; }
  sleep 5
done
pt desync --lease $L --turns 3 > $P/desync.json; head -c 1500 $P/desync.json; echo
for I in $X $Y; do pt lua --lease $L --inst $I --mod st12-watch 'return ST12.all()' > $P/notes-$I.json; pt lua --lease $L --inst $I --mod st12-watch 'return ST12.reg()' > $P/registry-$I.json; pt lua --lease $L --inst $I --mod st12-watch 'return ST12.al()' > $P/alliances-$I.json; done
for I in $X $Y; do cp $TESTENV/$I/Melange/Melange.log $P/Melange-$I.log; SESS=$(ls -t $TESTENV/$I/Melange/logs-va | head -1); cp $TESTENV/$I/Melange/logs-va/$SESS/events.jsonl $P/events-$I.jsonl; done
pt collect --lease $L > $P/collect.json; pt release --id $L > $P/release.json; head -c 300 $P/release.json; echo
echo PAIRDONE
