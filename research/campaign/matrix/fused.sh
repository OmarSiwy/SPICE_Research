#!/bin/bash
# One timed turn, two minutes: the same factors with fused products and without, in turn. ES-N2.
cd "$(dirname "$0")"; D=${MATRIX_DATA:-/home/claude/work/testbed-data-matrix}
for r in 1 2 3; do for k in kernels kernels-unfused; do $D/build/$k $D/logic_10k.dump; $D/build/$k $D/digital_pll.dump orders/digital_pll.metis.order; $D/build/$k $D/matrices/mgmt_protect.matrices orders/mgmt_protect.metis.order; done; done
