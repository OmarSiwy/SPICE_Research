#!/bin/bash
# One timed turn: stock ngspice with each of its solvers on real decks, then the linear part of mgmt_protect.
cd "$(dirname "$0")"
for case in gpio_control_block digital_pll caravel_clocking; do for solver in "" --sparse; do timeout 240 python3 -I stock.py $case --no-write $solver || echo "{\"case\": \"$case\", \"solver\": \"$solver\", \"over\": 240}"; done; done >> logs/stock.jsonl
RUNS='Y5c
mx-incomplete incomplete=1e-3
mx-incomplete incomplete=1e-2
es-stale' bash linear_time.sh mgmt_protect >> logs/linear_time_layout.jsonl
