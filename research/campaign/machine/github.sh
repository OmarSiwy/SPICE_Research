#!/bin/bash
# The same measurements on a rented runner: shared and of unknown make, so only ratios inside one job mean anything.
#   github.sh <split|loops|setup>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../../.." && pwd)
lscpu | grep -E 'Model name|L1d|L2|L3|^CPU\(s\)'; grep -o -m1 avx512f /proc/cpuinfo || true
cd "$root"
if [ "$1" = split ] || [ "$1" = setup ] || [ "$1" = symbolic ]; then
  git apply "$here/split.patch"
  (cd research/vs-ngspice && python3 -m ziglang build --cache-dir ../../.zig-cache -Drelease -Dprobe=true --prefix out) 2>&1 | tail -20
  git checkout -q src research/vs-ngspice                   # split.sh patches again; the driver stands
fi
case $1 in
split) bash "$here/split.sh" 5 tran_chain_100 tran_chain_1k logic_1k tran_chain_10k logic_10k ;;
loops) bash research/testbed/model/public.sh /tmp/model 2>&1 | tail -5; export MODEL=/tmp/model
  ln -s vera-src/lib /tmp/model/contract
  bash "$here/loops.sh" /tmp/loops 2>&1 | tail -20; cd /tmp/loops
  taskset -c 0 ./evaluate_loop cards.txt split 7 100 1000 10000
  taskset -c 0 ./evaluate_loop cards.txt shape 7 1000 10000
  taskset -c 0 ./evaluate_loop cards.txt memory 7 10000 100000
  taskset -c 0 ./evaluate_loop cards.txt mixed 7 4 8 16 32 64 256
  taskset -c 0 ./evaluate_loop cards.txt volts 5 1000
  for s in 8 32; do taskset -c 0 ./block_loop 7 $s 1000 10000; done ;;
kernels) bash research/testbed/model/public.sh /tmp/model 2>&1 | tail -5; export MODEL=/tmp/model
  ln -s vera-src/lib /tmp/model/contract
  bash "$here/loops.sh" /tmp/loops 2>&1 | tail -20; cd /tmp/loops; taskset -c 0 ./kernel_loop cards.txt 15 ;;
assemble) g++ -std=c++20 -O3 -march=native -mprefer-vector-width=512 -Wno-psabi "$here/assemble_loop.cpp" research/testbed/engine/circuit.cpp -o /tmp/assemble_loop
  (cd research/vs-ngspice && python3 -c "
import compare
for name in ('tran_chain_1k', 'logic_1k', 'tran_chain_10k', 'logic_10k', 'sram_10k', 'tran_post_2k'): open('/tmp/' + name, 'w').write(compare.CASES[name]().core_text())")
  cd /tmp; for r in 1 2; do taskset -c 0 ./assemble_loop 15 tran_chain_1k logic_1k tran_chain_10k logic_10k sram_10k tran_post_2k; done ;;
visits) bash research/testbed/model/public.sh /tmp/model 2>&1 | tail -5; export MODEL=/tmp/model
  ln -s vera-src/lib /tmp/model/contract
  bash "$here/loops.sh" /tmp/loops 2>&1 | tail -20; cd /tmp/loops
  for n in logic_1k logic_10k tran_chain_10k; do for s in 8 16; do taskset -c 0 ./visit_loop /tmp/loops/$n $s 9; done; done ;;
symbolic) bash "$here/symbolic.sh" tran_chain_10k logic_10k tran_post_2k sram_10k ring_10k tran_chain_100k ;;
setup) bash "$here/setup.sh" ;;
esac
