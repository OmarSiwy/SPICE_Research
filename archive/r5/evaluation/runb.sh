#!/bin/sh
# runb.sh: compile and time the kernels at each width, division form and compiler.
for v in "8 " "8 -DAPPROX" "4 -DAPPROX"; do set -- $v; for cc in ${CCS:-gcc clang}; do n=out/b_${cc}_$1$2; $cc -O3 -march=native -mprefer-vector-width=512 -ffp-contract=off -I. -DW=$1 $2 -o $n bench.c gen/kernels.c tables.c -lm 2>&1 | grep -E "error" | head; echo "== $cc W=$1 $2"; flock /home/claude/work/build/heavy.lock taskset -c 1 ./$n; done; done
