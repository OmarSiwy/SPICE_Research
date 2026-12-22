#!/bin/bash
# The loop of loop.cu built for the processor, against the testbed step by step: check_loop.sh <case> <width> ...
set -e
here=$(cd "$(dirname "$0")" && pwd); data=${TESTBED_DATA:-/home/claude/work/testbed-data}; work=$(mktemp -d)
g++ -O2 -std=c++17 -x c++ -o "$work/loop" "$here/loop.cu" -x none "$data/model/libmodel.so" -Wl,-rpath,"$data/model"
while [ $# -ge 2 ]; do
  "$data/build/testbed" tran "$1" ideas=r5w-W,cg-couple,ce-publish by=block width="$2" strict=1 stop=1e-3 problem="$work/p" waveform="$work/w" data="$data" > "$work/json" || { echo "$1: the testbed refused"; shift 2; continue; }
  python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print('==', *sys.argv[2:], 'testbed:', d['counts']['steps'], 'steps,', d['counts']['rejected'], 'rejected,', d['counts']['rounds'], 'rounds,', int(d['notes']['applications']), 'applications')" "$work/json" "$1" "$2"
  for kind in ${KINDS:-0}; do LOOP_KIND=$kind "$work/loop" "$work/p" "$2" - "$work/w" || echo "exit $?"; done
  shift 2
done
