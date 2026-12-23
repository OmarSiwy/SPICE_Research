#!/bin/bash
# acc.sh <case...>: the core at W = 1, 4, 8, 16 and ngspice against the fine run
S=/home/claude/work/window-scratch; cd /home/claude/work/cc-window/research/vs-ngspice
for c in "$@"; do timeout 560 python3 -B reference.py w1=$S/wrap/w1 w4=$S/wrap/w4 w8=$S/wrap/w8 w16=$S/wrap/w16 $c 2>&1 | cut -c1-330; done
