# replay of ev/ab/rec.wsr under the 1.2.0 files (spice version shown as 1.1.1 so the recorded rules' deps.sandtide matches)
. C:/Users/Jamin/AppData/Local/Temp/claude/s/343997517918/scratchpad/st12/env.sh
B=$EV/ab; mkdir -p $B/rep2
for i in $(seq 1 100); do pt lease --solo --agent sandtide-12 --purpose "sandtide-12: replay of the 1.1.1 recording under 1.2.0" --guards on,matchStarted,allowKills,allowWater --max-minutes 40 --wait 3600 --timeout 540 > $B/lease2.json; grep -q '"ok":true' $B/lease2.json && break; echo "lease wait $i"; done
grep -q '"ok":true' $B/lease2.json || { echo LEASE-BUSY; exit 3; }
L=$(j 'j.lease.id' < $B/lease2.json); X=$(j 'j.lease.inst' < $B/lease2.json); echo "LEASE $L $X"; I=$TESTENV/$X; LOG=$I/Melange/Melange.log
pt deploy --lease $L --build $BUILD --mods sandtide=$S/stage/sandtide-12-as111,kindjal="$STEAMMODS/kindjal",va-probe=$PROBE,st12-watch=$S/stage/st12-watch --only sandtide,kindjal,va-probe,st12-watch --ini Wormsign.Record=0 --ini Wormsign.ReplayAnyContent=1 --ini Rules.Dir=Melange/rules-st12 > $B/rep2/deploy.json; head -c 120 $B/rep2/deploy.json; echo
pt launch --lease $L --inst $X --ready-sec 420 > $B/rep2/launch.json; pt flow boot --lease $L --inst $X > $B/rep2/boot.json; head -c 100 $B/rep2/boot.json; echo
pt verb --lease $L --inst $X "wormsign.replay arm $B/rec.wsr" > $B/rep2/arm.json; head -c 500 $B/rep2/arm.json; echo
pt flow quick --humans 4 --lease $L --inst $X > $B/rep2/quick.json; head -c 200 $B/rep2/quick.json; echo
for i in $(seq 1 200); do grep -qE 'replay finished|replay failed|iverge|arm refused' $LOG && break; [ -f $TESTENV/.va/ended/$L.json ] && break; sleep 3; done
sleep 5
pt lua --lease $L --inst $X --mod st12-watch 'return ST12.all()' > $B/rep2/notes.json; pt lua --lease $L --inst $X --mod st12-watch 'return ST12.reg()' > $B/rep2/registry.json
cp $LOG $B/rep2/Melange.log; grep -E '\[wormsign\] replay|iverge|fields applied' $B/rep2/Melange.log | cut -c1-300
SESS=$(ls -t $I/Melange/logs-va | head -1); cp $I/Melange/logs-va/$SESS/events.jsonl $B/rep2-events.jsonl
pt collect --lease $L > $B/collect2.json; pt release --id $L > $B/release2.json; head -c 200 $B/release2.json; echo
echo AB2DONE
