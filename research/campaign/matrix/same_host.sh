#!/bin/bash
# One timed turn: ngspice with KLU and the held solve on one core of one machine, interleaved, three times.
cd "$(dirname "$0")"
for r in 1 2 3; do for c in logic_10k digital_pll caravel_clocking; do
  echo "stock $(timeout 200 python3 -I stock.py $c --no-write 2>&1 | tail -1)"
  RUNS="mx-incomplete incomplete=1e-3 share=1e-5 relative=1
Y5c share=1e-5 relative=1" bash linear_time.sh $c 1 | sed 's/^/linear /'
done; done
D=${MATRIX_DATA:-/home/claude/work/testbed-data-matrix}
for r in 1 2; do for k in kernels kernels-unfused; do
  $D/build/$k $D/logic_10k.dump | sed 's/^/kernel /'; $D/build/$k $D/digital_pll.dump orders/digital_pll.metis.order | sed 's/^/kernel /'; $D/build/$k $D/matrices/mgmt_protect.matrices orders/mgmt_protect.metis.order | sed 's/^/kernel /'
done; done
