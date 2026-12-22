#!/bin/bash
# The baseline table: KLU as ngspice calls it, the core's own tiles, and fronts, on every layout. Takes the lock.
#   bash baseline.sh > logs/baseline.jsonl
set -e
cd "$(dirname "$0")"
D=${MATRIX_DATA:-/home/claude/work/testbed-data-matrix}
O=/home/claude/work/ordering-data
exec 9>/home/claude/work/build/heavy.lock
for d in ${DESIGNS:-gpio_control_block digital_pll caravel_clocking RAM128 mgmt_protect housekeeping}; do
    flock 9
    $D/build/baseline $D/matrices/$d.matrices klu 2
    $D/build/baseline $D/matrices/$d.matrices $O/$d.metis.order 3
    for order in minimum_degree nested_dissection; do
        core/zig-out/bin/core-tiles $O/$d.pattern $order 3 | sed "s/{/{\"file\": \"$d\", \"core\": true, /"
    done
    flock -u 9
done
