#!/bin/bash
# The thin factor's line (docs/DECISIONS.md SO9): timed.sh spice-env research/thin-crew/run.sh <thin-crew> "<workers>..." <case>...
# Three turns a case on the cores timed.sh gives.
set -euo pipefail
program=$1 workers=$2; shift 2
for case in "$@"; do for turn in 1 2 3; do taskset -c "$CPUS" "$program" "/home/claude/work/decks/$case.txt" $workers 2>&1; done; done
