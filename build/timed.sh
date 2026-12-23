#!/bin/bash
# timed.sh <command>: a run whose result is a time. Alone on the machine:
# holds the build lock, stops new counting runs, waits for the running ones.
d=/home/claude/work/build
hit=
for a in "$*" "$@"; do
  case $a in *heavy.lock*) hit=1;; esac
  if [ -f "$a" ] && grep -qsI "heavy\.lock" "$a"; then hit=1; fi
done
[ -z "$hit" ] || { echo "timed.sh: take heavy.lock out of this command; timed.sh holds it" >&2; exit 2; }
exec flock $d/heavy.lock flock $d/turn.lock flock $d/quiet.lock python3 -I $d/alone.py "$@"
