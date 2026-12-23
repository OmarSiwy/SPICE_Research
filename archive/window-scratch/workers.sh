#!/bin/bash
# workers.sh <case...>: each answer on 2, 3 and 4 workers against one worker's, by bytes of the counts and rows
S=/home/claude/work/window-scratch; cd $S
only() { grep -E '^(status|steps|result|columns|row)' "$1"; }
for c in "$@"; do for w in 4 16; do for k in 1 2 3 4; do timeout 200 ./win-driver/bin/vs-driver decks/$c.txt out/$c.w$w.k$k workers=$k repeats=1 window=$w || echo "$c W=$w workers=$k FAILED"; [ $k = 1 ] || { cmp <(only out/$c.w$w.k1) <(only out/$c.w$w.k$k) && echo "$c W=$w workers=$k same, $(only out/$c.w$w.k$k | grep -c ^row) rows"; }; done; done; done
