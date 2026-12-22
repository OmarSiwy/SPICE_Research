#!/bin/bash
# The Rosenbrock methods against Newton on the clock: this program's own loop, sides interleaved, median of 5.
#   timed_steps.sh <data folder> <threads> <case> ...
# The evaluation runs on <threads> cores, factor (KLU) and solve on one, as the core's plan has it. ngspice's own time on the same
# machine stands beside it. What the clock includes and the core would not have: this program's assembly, which nobody tuned.
data=$1 threads=$2; shift 2
for c in "$@"; do
  for k in 1 2 3 4 5; do for i in "" c-ros3p c-row; do
    "$data/build/testbed" tran "$c" data="$data" ideas="$i" klu=1 clock=1 threads="$threads" added=0 | python3 -c "
import json, sys
r = json.load(sys.stdin); p = r['parts']
print('$c', '${i:-newton}', $threads, round(r['seconds'], 4), *(round(p[k], 4) for k in ('evaluate', 'factor', 'solve')), r['counts']['factors'], r['counts']['solves'])"
  done; done
done | python3 -c "
import sys, statistics as s, collections
rows = collections.defaultdict(list)
for line in sys.stdin:
    f = line.split(); rows[tuple(f[:3])].append([float(v) for v in f[3:]])
print('case method threads | loop, evaluate, factor, solve in s (median of 5) | factors solves | newton over it')
base = {}
for (case, who, n), v in rows.items():
    m = [s.median(c) for c in zip(*v)]
    base.setdefault(case, m)
    print(case, who, n, '|', *('%.3f' % x for x in m[:4]), '| %d %d |' % tuple(m[4:]), ' '.join('%.2f' % (a / b) for a, b in zip(base[case][:4], m[:4])))
"
