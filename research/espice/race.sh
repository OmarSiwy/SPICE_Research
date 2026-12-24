#!/usr/bin/env bash
# race.sh <workers> <label=espice>...: cover.py for each ESpice and for our core by turns, a lock window at a time, until all have
# run every circuit. A window that ends DISTURBED is dropped and run again.
set -u
W=/home/omare/Documents/Projects/Ongoing/spice-work/claude/work
here=$(cd "$(dirname "$0")" && pwd)
out=${COVERAGE:-/home/omare/Documents/Projects/Ongoing/spice-work/coverage}/espice
workers=$1; shift
turns=""; places=()
for one in "$@" core=none; do
  turns+="python3 -I $here/cover.py ${one#*=} ${one%%=*} workers=$workers seconds=80; "
  places+=("$out/${one%%=*}.$workers"); mkdir -p "$out/${one%%=*}.$workers"
done
for window in $(seq 60); do
  stamp=$(mktemp) log=$(mktemp)
  bash "$W/build/timed.sh" bash -c "$turns" > "$log" 2>&1
  cat "$log"
  if grep -q DISTURBED "$log"; then
    find "${places[@]}" -name '*.json' -newer "$stamp" -delete
  elif [ "$(grep -c '^all done' "$log")" = ${#places[@]} ]; then
    exit 0
  fi
  grep -q Traceback "$log" && exit 1
done
exit 1
