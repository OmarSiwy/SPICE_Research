#!/bin/bash
# race.sh <driver> <case> <tries> <W...>: how often an answer on several workers is not one worker's
cd /home/claude/work/window-scratch; d=$1; c=$2; t=$3; shift 3
only() { grep -E '^(status|steps|row)' "$1" | md5sum; }
for w in "$@"; do ./$d-driver/bin/vs-driver decks/$c.txt out/r1 workers=1 repeats=1 window=$w; a=$(only out/r1); ./$d-driver/bin/vs-driver decks/$c.txt out/r1b workers=1 repeats=1 window=$w; [ "$a" = "$(only out/r1b)" ] || echo "$c W=$w one worker differs from itself"
for k in 2 3 4; do bad=0; for i in $(seq $t); do ./$d-driver/bin/vs-driver decks/$c.txt out/rk workers=$k repeats=1 window=$w; [ "$a" = "$(only out/rk)" ] || { bad=$((bad+1)); cp out/rk out/bad.$c.$w.$k; }; done; echo "$c W=$w workers=$k: $bad of $t differ"; done; done
