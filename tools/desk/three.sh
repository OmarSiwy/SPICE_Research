# three.sh <workers>: card-pin (4a3d5657), whole-now (f94d8910) and today (9352a696) in turns, fresh copies each turn, least of 3 runs a process
W=$1; T=$(mktemp -d -p /dev/shm)
for c in logic_1k tran_post_2k mesh_600 logic_10k sram_10k ring_10k digital_pll digital_pll_use; do r=3; [ $c = digital_pll_use ] && r=1
 for i in 1 2 3 4 5; do for v in card-pin whole-now today; do cp /home/claude/work/bin/$v/bin/vs-driver $T/$v.$i
  $AT $T/$v.$i /home/claude/work/decks/$c.txt $T/a workers=$W repeats=$r > /dev/null 2>&1; echo "$c $v $(grep -oE '^run_ns.*' $T/a)" >> $T/all; rm $T/$v.$i; done; done; done
python3 - $T/all $W <<'P'
import sys,statistics as s,collections,math
d=collections.defaultdict(list)
for l in open(sys.argv[1]):
    p=l.split(); d[p[0],p[1]].append(min(map(float,p[3:]))/1e6)
g=[];h=[]
for c in dict.fromkeys(k[0] for k in d):
    a,b,t=(s.median(d[c,v]) for v in ("card-pin","whole-now","today")); g.append(t/b); h.append(t/a)
    print(f"{c:16} {sys.argv[2]} allowed: pinned {a:7.1f}  afternoon {b:7.1f}  now {t:7.1f} ms   {t/a:.2f} of pinned, {t/b:.2f} of the afternoon's")
print("mean", round(math.exp(sum(map(math.log,h))/len(h)),3), "of pinned,", round(math.exp(sum(map(math.log,g))/len(g)),3), "of the afternoon's")
P
rm -rf $T
