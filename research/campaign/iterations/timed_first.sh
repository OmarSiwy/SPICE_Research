#!/bin/bash
# The first timed run: the kernel alone, then the relaxation against ngspice on logic_10k, one core, interleaved.
cd "$(dirname "$0")"; D=${TESTBED_DATA:?}
uptime; $D/build/kernel_time $D/cases/logic_10k.txt
REPEATS=${REPEATS:-3} python3 cloud/time.py logic_10k 1 "$@"
uptime
