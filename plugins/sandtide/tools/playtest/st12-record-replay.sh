# solo lease: record a 4-team Sandtide 1.1.1 match, replay it under 1.2.0 (both with the WIRE-logging client)
. C:/Users/Jamin/AppData/Local/Temp/claude/s/343997517918/scratchpad/st12/env.sh
B=$EV/ab; mkdir -p $B/rec $B/rep
for i in $(seq 1 100); do pt lease --solo --agent sandtide-12 --purpose "sandtide-12: 4-team Sandtide 1.1.1 recording replayed by 1.2.0" --guards on,matchStarted,allowKills,allowWater --max-minutes 50 --wait 3600 --timeout 540 > $B/lease.json; grep -q '"ok":true' $B/lease.json && break; echo "lease wait $i"; done
grep -q '"ok":true' $B/lease.json || { echo LEASE-BUSY; exit 3; }
L=$(j 'j.lease.id' < $B/lease.json); X=$(j 'j.lease.inst' < $B/lease.json); echo "LEASE $L $X"; I=$TESTENV/$X; LOG=$I/Melange/Melange.log
echo "$L $X" > $B/cur
useset() { rm -rf $I/Mods/sandtide; cp -r $S/stage/$1 $I/Mods/sandtide; sha256sum $I/Mods/sandtide/sim/main.lua $I/Mods/sandtide/client/init.lua; }
pt deploy --lease $L --build $BUILD --mods sandtide=$S/stage/sandtide-111,kindjal="$STEAMMODS/kindjal",va-probe=$PROBE,st12-watch=$S/stage/st12-watch --only sandtide,kindjal,va-probe,st12-watch --ini Wormsign.Record=1 --ini Wormsign.ReplayAnyContent=1 --ini Rules.Dir=Melange/rules-st12 > $B/deploy.json; head -c 200 $B/deploy.json; echo
# ---- record under 1.1.1
useset sandtide-111
pt launch --lease $L --inst $X --ready-sec 420 > $B/rec/launch.json; pt flow boot --lease $L --inst $X > $B/rec/boot.json; head -c 100 $B/rec/boot.json; echo
pt verb --lease $L --inst $X "rules.local off" >/dev/null
pt rpc --lease $L --inst $X rules.set "$(cat $S/rules4.json)" > $B/rec/rules.json; head -c 200 $B/rec/rules.json; echo
pt verb --lease $L --inst $X "rules.local on" > /dev/null
pt flow quick --humans 4 --lease $L --inst $X > $B/rec/quick.json; head -c 200 $B/rec/quick.json; echo
for i in $(seq 1 240); do n=$(grep -c 'sandtide: turn start' $LOG); [ "$n" -ge 10 ] && break; [ -f $TESTENV/.va/ended/$L.json ] && { echo LEASE-ENDED; break; }; sleep 5; done
echo "turns $n"; sleep 3
W=$(ls -t $I/Melange/replays-va/wsr-*.wsr | head -1); cp $LOG $B/rec/Melange.log; stopgame $X; sleep 3; cp "$W" $B/rec.wsr; echo "wsr $W"; ls -l $B/rec.wsr
# ---- replay under 1.2.0
useset sandtide-12
pt launch --lease $L --inst $X --ready-sec 420 > $B/rep/launch.json; pt flow boot --lease $L --inst $X > $B/rep/boot.json; head -c 100 $B/rep/boot.json; echo
pt verb --lease $L --inst $X "wormsign.replay arm $B/rec.wsr" > $B/rep/arm.json; head -c 300 $B/rep/arm.json; echo
pt flow quick --humans 4 --lease $L --inst $X > $B/rep/quick.json; head -c 200 $B/rep/quick.json; echo
for i in $(seq 1 200); do grep -qE 'replay finished|replay failed|iverge|arm refused' $LOG && break; [ -f $TESTENV/.va/ended/$L.json ] && break; sleep 3; done
pt lua --lease $L --inst $X --mod st12-watch 'return ST12.all()' > $B/rep/notes.json; pt lua --lease $L --inst $X --mod st12-watch 'return ST12.reg()' > $B/rep/registry.json
cp $LOG $B/rep/Melange.log; grep -E '\[wormsign\] replay|iverge|fields applied' $B/rep/Melange.log | cut -c1-260
pt collect --lease $L > $B/collect.json; pt release --id $L > $B/release.json; head -c 200 $B/release.json; echo
echo ABDONE
