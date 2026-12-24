#!/usr/bin/env bash
# The line of README.md, section 3: the card path (card-window) in turns with the pinned driver of main 4a3d5657, and the
# newest main's beside it, on four cores of one group. A process runs three times and its first run is left out of the
# medians: it opens the card's driver, which the line has outside and reported. A session's time is its operating point and its transient.
# Usage: line.sh <deck> <lanes> <turns> <folder of the pinned vs-driver> <folder of the newest> <folder of card-window>
# Run under build/timed.sh; a run that ends DISTURBED is void.
set -eu
deck=$1 lanes=$2 turns=$3 pinned=$4 newest=$5 card=$6
out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
for _ in $(seq "$turns"); do
  "$pinned/vs-driver" "$deck" "$out/a" workers=4 repeats=3 > /dev/null; sed -n 's/^run_ns //p' "$out/a" >> "$out/pinned"
  "$card/card-window" "$deck" on=cuda lanes="$lanes" workers=4 runs=3 2>&1 | sed -n 's/.*ms: op \([0-9.]*\), transient \([0-9.]*\) .*/\1 \2/p' | awk '{printf "%s%.0f", (NR > 1 ? " " : ""), ($1 + $2) * 1e6} END {print ""}' >> "$out/card"
  "$newest/vs-driver" "$deck" "$out/a" workers=4 repeats=3 > /dev/null; sed -n 's/^run_ns //p' "$out/a" >> "$out/newest"
done
python3 -I - "$out" "$(basename "$deck" .txt)" "$lanes" <<'P'
import statistics, sys
out, deck, lanes = sys.argv[1:]
rows = {name: [[int(x) / 1e6 for x in line.split()] for line in open(f"{out}/{name}")] for name in ("pinned", "card", "newest")}
warm = {name: [x for row in of for x in row[1:]] for name, of in rows.items()}
median = {name: statistics.median(of) for name, of in warm.items()}
for name, of in warm.items():
    print(f"{deck} {name:7} {median[name]:7.1f} ms ({min(of):.1f} to {max(of):.1f}, {len(of)} runs); first of a process {statistics.median(row[0] for row in rows[name]):.1f}")
print(f"{deck} W {lanes}: the card path takes {median['card'] / median['pinned']:.3f} of the pinned driver, {median['card'] / median['newest']:.3f} of the newest main's")
P
