#!/bin/bash
# On a runner: what the plain decks pay. a-timed at <hash>, then the present one without the factor of the matrix itself,
# with its call but no comparison of rows, and as it is.
#   tree_sides.sh <hash> <pairs> <case>,...
set -e
here=$(cd "$(dirname "$0")" && pwd); export MATRIX_DATA=/home/claude/work/testbed-data TESTBED_DATA=/home/claude/work/testbed-data IDEA=a-timed
bash "$here/../combined/prepare.sh" layouts in_use "before=$1"
make -s -j4 -C "$here/../../testbed" BUILD=$MATRIX_DATA/testbed-build
now=$MATRIX_DATA/testbed-build/testbed
for case in ${3//,/ }; do taskset -c 0 $now tran "$case" data=$MATRIX_DATA ideas=a-timed factor=held | python3 -c 'import json, sys; r = json.load(sys.stdin); print(sys.argv[1], r["counts"]["iterations"], "solves,", {k: v for k, v in r["notes"].items() if "asked" in k or "whole" in k})' "$case"; done
for cores in 1 2; do
  echo "== $cores core(s)"
  CORES=$([ $cores = 1 ] && echo 0 || echo 0,2) python3 "$here/pairs.py" "$2" "$3" "/tmp/before/build/testbed factor=held threads=$cores" "$now factor=held threads=$cores whole_matrix=0" "$now factor=held threads=$cores many=1000" "$now factor=held threads=$cores"
done
