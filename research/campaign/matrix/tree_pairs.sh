#!/bin/bash
# On a runner: a-timed as it was at <hash> against the present one with whole_matrix=1, back to back, on one core and on two.
#   tree_pairs.sh <hash> <pairs> <case>[@f|^f],... [cores: "1 2"]
set -e
here=$(cd "$(dirname "$0")" && pwd); export MATRIX_DATA=/home/claude/work/testbed-data TESTBED_DATA=/home/claude/work/testbed-data IDEA=a-timed
bash "$here/../combined/prepare.sh" layouts in_use "before=$1"
make -s -j4 -C "$here/../../testbed" BUILD=$MATRIX_DATA/testbed-build
(cd "$here" && python3 -c 'import sys, long_steps; [long_steps.deck(c) for c in sys.argv[1].split(",") if not c.endswith("_use")]' "$3")
for cores in ${4:-1 2}; do
  echo "== $cores core(s)"
  CORES=$([ "$cores" = 1 ] && echo 0 || echo 0,2) python3 "$here/pairs.py" "$2" "$3" "/tmp/before/build/testbed factor=auto threads=$cores" "$MATRIX_DATA/testbed-build/testbed factor=auto threads=$cores whole_matrix=1"
done
