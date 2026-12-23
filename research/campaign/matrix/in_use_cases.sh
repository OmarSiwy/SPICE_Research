#!/bin/bash
# digital_pll_use and caravel_clocking_use on a runner: deck, settled start, ngspice's run; with --fine its fine run too.
set -euo pipefail
cd "$(dirname "$0")"; export MATRIX_DATA=${TESTBED_DATA:-/home/claude/work/testbed-data}
for d in digital_pll_use caravel_clocking_use; do
  [ -e "$MATRIX_DATA/cases/$d.txt" ] || { python3 in_use.py "$d"; python3 -I stock.py "$d" | cut -c1-300; }
  [ "${1:-}" != --fine ] || [ -e "$MATRIX_DATA/cases/$d.fine" ] || python3 -I stock.py "$d" --fine | cut -c1-300
done
