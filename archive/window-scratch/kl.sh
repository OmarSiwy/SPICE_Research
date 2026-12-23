#!/bin/bash
# kl.sh <driver> <case> <W...>: counts on the kill-line decks, one worker
cd /home/claude/work/window-scratch; d=$1; c=$2; shift 2
for w in "$@"; do ./$d-driver/bin/vs-driver kl/$c.txt out/kl.$c.w$w workers=1 repeats=1 window=$w && echo "$c $w $(grep -E '^(status|steps)' out/kl.$c.w$w | tr '\n' ' ')" >> kl.log; done
