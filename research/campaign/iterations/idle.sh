#!/bin/bash
# What skipping a block's idle second solve saves: idle.sh <case> ... (counts; made for a runner)
data=${TESTBED_DATA:-/home/claude/work/testbed-data}
for c in "$@"; do for o in linear=0 linear=1; do
  "$data/build/testbed" tran "$c" ideas=ci-relax-packed $o data="$data" profile=1 added=1 | python3 -c "
import json, sys
d = json.load(sys.stdin); n = d['notes']
print('$c $o block solves %d, skipped %d, evaluations %d, tests %d, steps %d, added %s' % (n['block_iterations'], n['idle_solves_skipped'], d['counts']['evaluations'], n['replay_tests'], d['counts']['steps'], d.get('added')))"
done; done
