B=/home/claude/work/bin/whole-now/bin/vs-driver; T=$(mktemp -d -p /dev/shm)
for c in logic_1k logic_10k sram_10k digital_pll; do for w in 1 4; do for i in 1 2 3; do for v in free exact; do
  cp $B $T/$v; o=""; [ $v = exact ] && o="linear=sparse_lu"
  taskset -c $(seq -s, ${CPUS%%-*} $((${CPUS%%-*}+w-1))) $T/$v /home/claude/work/decks/$c.txt $T/a workers=$w repeats=3 $o > $T/log 2>&1 || { echo "$c $v: $(tail -1 $T/log | cut -c1-160)"; }
  echo "$c $w $v $(grep -oE 'run_ns.*' $T/a | head -1)" >> $T/all; done; done; done; done
python3 - $T/all <<'P'
import sys,statistics,collections
d=collections.defaultdict(list)
for l in open(sys.argv[1]):
    p=l.split(); x=[float(v) for v in p[4:] if v.replace('.','').isdigit()]
    if x: d[(p[0],p[1],p[2])].append(min(x)/1e6)
for (c,w,v) in d:
    if v=="free": a,b=statistics.median(d[(c,w,v)]),statistics.median(d[(c,w,"exact")]); print(f"{c:12} {w} core(s): fast solver {a:7.1f} ms, refused {b:7.1f} ms, {b/a:.2f}x")
P
rm -rf $T
