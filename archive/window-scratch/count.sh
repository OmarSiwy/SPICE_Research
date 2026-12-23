#!/bin/bash
# count.sh <driver> <lanes...>: the window's counts on the busy decks
S=/home/claude/work/window-scratch; cd $S; d=$1; shift
for c in ${CASES:-ring_100 logic_100 sram_100 sampler_100}; do for w in "$@"; do timeout 550 ./$d-driver/bin/vs-driver decks/$c.txt out/$c.w$w workers=${WORKERS:-1} repeats=1 window=$w; echo "$c W=$w $(grep -E '^(steps|status)' out/$c.w$w | tr '\n' ' ')"; done; done
