#!/bin/bash
# ab.sh <variant> <pattern> <kernel prefix...>: base and variant alternated, four processes each, one lock.
v=$1; p=$2; shift 2; A=/home/claude/work/r5/audit-linear
for i in 1 2 3 4; do for b in base $v; do $A/bin/var-$b/bin/hotpath-variants $A/pat/$p.bin "$@" 2>&1 | grep -E "min_us|hash" | sed "s/^/$b\t/"; done; done > $A/logs/ab.$v.$p.txt
python3 - $A/logs/ab.$v.$p.txt $v $p <<'P'
import sys,collections
d=collections.defaultdict(lambda: collections.defaultdict(list)); h=collections.defaultdict(set); last=None
for l in open(sys.argv[1]):
    w=l.rstrip().split('\t')
    if 'hash' in l:
        if last: h[last].add(l.split()[-1])
        last=None; continue
    last=w[1]; d[w[1]][w[0]].append((float(w[3]),float(w[5])))
for k,x in d.items():
    b=min(a for a,_ in x['base']); v=min(a for a,_ in x[sys.argv[2]])
    print(f"{sys.argv[3]:14s} {k:28s} base {b:10.1f} us  {sys.argv[2]} {v:10.1f} us  x{b/v:.3f}  medians {min(m for _,m in x['base']):.1f} {min(m for _,m in x[sys.argv[2]]):.1f}  same bits {len(h[k])<=1}")
P
