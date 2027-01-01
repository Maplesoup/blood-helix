#!/bin/sh
# Five machines, each a process with a folder of its own, that keep three copies: they find each other, lose their leader again and again while a sixth has eight
# write, lose a disk, have one that rots, and are made anew from a backup.   sh apps/helix/check.sh [FOLDER OF AN EARLIER CHECK]
set -eu; OLD=${1:-}; cd "$(dirname "$0")/../.."; R=$PWD; D=$(mktemp -d /tmp/helix.XXXXXX); echo "in $D"
P1=""; P2=""; P3=""; P4=""; P5=""; P6=""; trap 'kill -9 $P1 $P2 $P3 $P4 $P5 $P6 2>/dev/null || true' EXIT
if [ -n "$OLD" ]; then cp -r "$OLD/graft" "$OLD/helix" "$OLD/releases" "$OLD/graft.pub" "$OLD/.graft" "$D/"; cd "$D"; else
  blood build graftctl.main --release --export-rt -o "$D/graft" > "$D/log" 2>&1 || { cat "$D/log"; exit 1; }
  blood build helixapp.main --release -o "$D/helix" > "$D/log" 2>&1 || { cat "$D/log"; exit 1; }
  cd "$D"; mkdir -p src/pkg src/apps; cp -r "$R/std" src/; for p in helix cells graft bsqlite verify; do cp -r "$R/pkg/$p" src/pkg/; done; cp -r "$R/apps/helix" "$R/apps/poke" src/apps/
  cd src; echo 'Workspace { members: ["std", "pkg/*", "apps/*"] }' > workspace.blood; "$D/graft" key > ../said; "$D/graft" group > ../said; "$D/graft" build apps/helix > ../said 2>&1 || { cat ../said; exit 1; }
  # Another release, in which the actor remembers one thing more.
  sed -i 's/^    ticking: bool = false,/    mood: u64 = 0\n&/' pkg/helix/records.blood; if "$D/graft" build apps/helix > ../said 2>&1; then echo "a step has to be written"; exit 1; fi
  sed -i 's/fill_in()/0/' apps/helix/history/change.blood; "$D/graft" build apps/helix > ../said 2>&1 || { cat ../said; exit 1; }
  cp -r releases graft.pub .graft ../; cd ..; fi
A="$D/graft"; B=${BASE:-7710}; L1="$D/releases/helixapp-1.so"
bad() { echo "FAILED: $1"; q 6 state || true; tail -n 3 n*/run.log; exit 1; }
q() { n=$1; shift; (cd "$D/n$n" && timeout 120 "$D/helix" "$@"); }
up() { (cd "$D/n$1"; exec "$A" run >> run.log 2>&1) & eval "P$1=$!"; }
first() { i=$1; shift; (cd "$D/n$i"; exec "$A" run "$L1" --at 127.0.0.1 --port $((B+10*i)) "$@" > run.log 2>&1) & eval "P$i=$!"; sleep 1.5; }
for i in 1 2 3 4 5 6; do mkdir -p n$i/.graft; cp graft.pub n$i/; cp .graft/group n$i/.graft/
  echo "{\"file\":\"records.db\",\"place\":\"rack$((i % 4))\",\"gone\":4,\"compare\":60,\"look\":2,\"backup\":\"$D/backup\",\"backup_every\":5}" > n$i/helix.json; done; echo '{}' > n6/helix.json
leader() { q 6 state | sed -n 's/^machine \([0-9]*\).*leads.*/\1/p'; }
# So many of all are there, and so many of them are spare.
until_state() { t=0; until S=$(q 6 state 2>/dev/null) && [ "$(echo "$S" | grep -c '^machine')" = "$1" ] && [ "$(echo "$S" | grep -c spare)" = "$2" ] && ! echo "$S" | grep -q 'SILENT'; do sleep 0.3; t=$((t+1)); [ $t -lt ${3:-150} ] || bad "there should be $1, $2 of them spare"; done; }
sq() { python3 -I -c "import sqlite3,sys;print(sqlite3.connect(sys.argv[1]).execute(sys.argv[2]).fetchone()[0])" "$@"; }
echo "one or two alone begin nothing"; first 1; first 2 --join 127.0.0.1:$((B+10)); sleep 3; [ "$(sq n1/records.db 'select count(*) from facts')" = 0 ] || bad "it should wait for the third"
echo "three do, and more are spare"; first 3 --join 127.0.0.1:$((B+10)); first 4 --join 127.0.0.1:$((B+10)); first 5 --join 127.0.0.1:$((B+10)); first 6 --join 127.0.0.1:$((B+10)); until_state 5 2
q 1 put a 1; [ "$(q 4 get a)" = 1 ] || bad get; q 5 once a 2 2>/dev/null && bad "there was one"; q 2 once b "two words"; [ "$(q 3 list)" = "a
b" ] || bad list; q 6 drop b; q 1 get b 2>/dev/null && bad "it was dropped"
q 1 bench; q 6 bench; q 6 hammer 1 3; q 6 hammer 32 3 || bad "all should be there"
echo "another release takes over on all machines while eight write"
# Whoever writes ends with the release that it is in, so it is one short round after the other. What was said to be saved has to be there each time.
(k=0; while [ ! -e upgraded ]; do k=$((k+1)); q 6 hammer 8 1 >> rounds.out 2>&1 || true; done; q 6 hammer 8 1 >> rounds.out 2>&1 || true) & H=$!; sleep 2
(cd n1; timeout 200 "$A" upgrade "$D/releases/helixapp-2.so" --trial 1) > said 2>&1 || { cat said; bad upgrade; }; touch upgraded; wait $H
O=$(grep -c " 0 missing" rounds.out || true); N=$(grep -vc " 0 missing" rounds.out || true); [ "$O" -gt 2 ] && [ "$N" -le 2 ] && ! grep -q "[1-9][0-9]* missing" rounds.out || { cat rounds.out; bad "all should be there"; }; echo "   $O rounds of writing with nothing missing"; until_state 5 2
echo "whoever leads is killed, or stopped for a while, six times while eight write"
q 6 hammer 8 45 > hammer.out 2>&1 & H=$!; sleep 1
for i in 1 2 3 4 5 6; do N=$(leader); eval "X=\$P$N"; if [ $((i % 3)) = 0 ]; then kill -STOP $X; sleep 3; kill -CONT $X; else kill -9 $X; sleep 2; up $N; fi; sleep 4; done
wait $H || { cat hammer.out; bad "something is missing"; }; echo "   $(cat hammer.out)"; until_state 5 2
echo "a disk is lost, and later that of whoever leads"
for w in other leads; do N=$(leader); [ $w = leads ] || N=$(( N % 5 + 1 )); eval "kill -9 \$P$N"; rm -f n$N/records.db n$N/records.db-wal n$N/records.db-shm; sleep 1; up $N; sleep 3; until_state 5 2; [ "$(q 6 get a)" = 1 ] || bad "a should be there"; done
echo "one has a record that is not what was written"; N=$(( $(leader) % 5 + 1 )); eval "kill -9 \$P$N"; sleep 0.5
python3 -I - "n$N/records.db" <<'X'
import sqlite3,sys
c=sqlite3.connect(sys.argv[1]); c.execute("update records set value=x'39' where key='a'"); assert c.total_changes>0; c.commit(); c.execute('pragma wal_checkpoint(truncate)'); c.close()
X
up $N; t=0; until ls n$N/records.db.bad-* > /dev/null 2>&1; do sleep 0.5; t=$((t+1)); [ $t -lt 80 ] || bad "it should have been found"; done; until_state 5 2; [ "$(q 6 get a)" = 1 ] || bad "a should be 1"
cat > same.py <<'X'
import sqlite3,glob
r={f:sqlite3.connect(f).execute("select key,value from records where gen=(select value from facts where name='gen') order by key").fetchall() for f in sorted(glob.glob('n?/records.db'))}
v=list(r.values()); assert len(v)==5 and all(x==v[0] for x in v), [(f,len(x)) for f,x in r.items()]
print('   the same',len(v[0]),'records in five files, which SQLite itself can read')
X
t=0; until python3 -I same.py > same.out 2>&1; do sleep 1; t=$((t+1)); [ $t -lt 90 ] || { cat same.out; bad "all should have the same"; }; done; cat same.out; until_state 5 2
echo "all are gone, and it begins again from a backup"; sleep 6; for i in 1 2 3 4 5; do eval "kill -9 \$P$i"; done; sleep 0.5; mkdir old; for i in 1 2 3 4 5; do mkdir old/n$i; mv n$i/records.db* old/n$i/; done
Z=$(ls backup/*.db | tail -1); "$D/helix" restore "$Z" n1/records.db 1 rack1 || bad restore
# The one with the backup comes last, when the others have begun without it.
for i in 2 3 4 5; do up $i; sleep 0.5; done; until_state 4 1; q 6 get a 2>/dev/null && bad "there is nothing yet"; up 1; until_state 5 2; [ "$(q 6 get a)" = 1 ] || bad "a should be there again"
[ "$(ls n*/records.db.closed | wc -l)" -ge 3 ] || bad "the others should have gone over"
echo "two groups that both have records keep them, and the newer one saves nothing more, until somebody chooses"
stop() { for i in "$@"; do eval "kill -9 \$P$i"; done; sleep 0.5; }
aside() { to=$1; shift; mkdir "$to"; for i in "$@"; do mkdir "$to/n$i"; mv n$i/records.db* "$to/n$i/"; done; }
stop 1 2 3 4 5; aside older 1 2 3 4 5; for i in 2 3 4; do up $i; done; t=0; until q 2 put z 9 2>/dev/null; do sleep 1; t=$((t+1)); [ $t -lt 40 ] || bad "three should begin"; done
"$D/helix" restore "$Z" n5/records.db 5 rack1 || bad restore; up 5; t=0; until q 2 state | grep -q "Choose one"; do sleep 1; t=$((t+1)); [ $t -lt 40 ] || bad "somebody should be told"; done
q 2 put y 9 2>/dev/null && bad "nothing should be saved there"; [ "$(q 2 get z)" = 9 ] || bad "what it had should be there"; q 5 put y 8 || bad "the older one goes on"
stop 2 3 4; aside newer 2 3 4; for i in 1 2 3 4; do up $i; sleep 0.5; done; until_state 5 2; [ "$(q 6 get a) $(q 6 get y)" = "1 8" ] || bad "all should be in the older one"
echo "all stop at once and start again"; for i in 1 2 3 4 5; do eval "kill -9 \$P$i"; done; sleep 1; for i in 1 2 3 4 5; do up $i; sleep 0.3; done; until_state 5 2; [ "$(q 6 get a)" = 1 ] || bad "a should still be there"
q 6 state; echo "helix: ok"
