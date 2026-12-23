#!/bin/bash
# On a runner: a-timed at <hash> first, then the present one once for each line of settings (whole_matrix=1 among them where it is wanted), back to back; the counts of each before.
#   tree_sides.sh <hash> <pairs> <case>[@f|^f],... "<cores>" "<settings>" ["<settings>" ...]
set -e
here=$(cd "$(dirname "$0")" && pwd); export MATRIX_DATA=/home/claude/work/testbed-data TESTBED_DATA=/home/claude/work/testbed-data IDEA=a-timed
before=$1 pairs=$2 list=$3 all=$4; shift 4
bash "$here/../combined/prepare.sh" layouts in_use "before=$before"
make -s -j4 -C "$here/../../testbed" BUILD=$MATRIX_DATA/testbed-build
(cd "$here" && python3 -c 'import sys, long_steps; [long_steps.deck(c) for c in sys.argv[1].split(",") if not c.endswith("_use")]' "$list")
now=$MATRIX_DATA/testbed-build/testbed
for case in ${list//,/ }; do for set in "$@"; do $now tran "$case" data=$MATRIX_DATA ideas=a-timed factor=held $set | python3 -c 'import json, sys; r = json.load(sys.stdin); c = r["counts"]; print(sys.argv[1], "|", sys.argv[2], "|", c["steps"], c["rejected"], c["iterations"], c["solves"], {k: v for k, v in r["notes"].items() if k in ("asked", "asked_gticks", "whole_factors", "whole_solves", "whole_gticks", "renewed", "dropped")})' "$case" "$set"; done; done
for cores in $all; do
  echo "== $cores core(s)"
  sides=("/tmp/before/build/testbed factor=auto threads=$cores"); for set in "$@"; do sides+=("$now threads=$cores $set"); done
  CORES=$([ "$cores" = 1 ] && echo 0 || echo 0,2) python3 "$here/pairs.py" "$pairs" "$list" "${sides[@]}"
done
