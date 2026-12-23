#!/bin/bash
# sweep.cu on a processor, on real windows of logic_10k: the arithmetic a card would do, before a card is rented. In research/testbed.
set -e
data=${TESTBED_DATA:-/home/claude/work/testbed-data}; work=$(mktemp -d); here=$(cd "$(dirname "$0")" && pwd)
g++ -O2 -std=c++17 -Wall -Wextra -x c++ -o "$work/sweep" "$here/sweep.cu"
python3 -c "import sys; sys.path[:0] = ['$here/..']; import tally; tally.ready('logic_10k')"
for at in 3 10 18; do
  "$data/build/testbed" tran logic_10k ideas=r5w-W,cg-couple,ce-publish by=block strict=1 stop=1e-3 width=32 snapshot="$work/window" at=$at data="$data" > /dev/null
  echo "round $at"; "$work/sweep" "$work/window" 1e-3 6
done
