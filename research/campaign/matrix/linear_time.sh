#!/bin/bash
# The linear part of whole transients, by piece, on one core. Alone on the machine:
#   /home/claude/work/build/timed.sh bash linear_time.sh logic_10k [repeats] >> logs/linear_time.jsonl     (RUNS: other runs, one a line)
D=${MATRIX_DATA:-/home/claude/work/testbed-data-matrix}; case=$1; here=$(cd "$(dirname "$0")" && pwd)
order=$here/orders/$case.metis.order; [ -f "$order" ] || order=amd
all='fronts
es-stale
Y5c
mx-incomplete incomplete=1e-2
mx-incomplete incomplete=1e-3
es-stale volts=0
Y5c volts=0
mx-incomplete incomplete=1e-2 volts=0'
for repeat in $(seq "${2:-1}"); do while read -r line; do
    set -- $line
    echo "{\"case\": \"$case\", \"run\": \"$line\", \"result\": $("$D/testbed-build/testbed" tran "$case" "data=$D" "ideas=$1" "order=$order" "${@:2}")}"
done <<< "${RUNS:-$all}"; done
