#!/bin/bash
# The matrix batch's layout transients on a runner: layout_cases.sh <name> ... (deck, settled start, ngspice's run, fine run).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); export MATRIX_DATA=${TESTBED_DATA:-/home/claude/work/testbed-data}
mkdir -p "$MATRIX_DATA/designs"; make -s -C "$here/../../testbed"; ln -sfn "$MATRIX_DATA/build" "$MATRIX_DATA/testbed-build"
cd "$here/../matrix"
for d in "$@"; do
  [ ! -e "$MATRIX_DATA/cases/$d.fine" ] || continue
  python3 -I designs.py "$d" > /dev/null; python3 -I settle.py "$d"; python3 -I stock.py "$d" | cut -c1-200; python3 -I stock.py "$d" --fine | cut -c1-200
done
