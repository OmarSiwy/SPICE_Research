#!/bin/bash
# Every timing of this batch on a bare Ubuntu machine: the wake lists, the moves in and out of packed blocks, lossy lines, tangents.
# Needs the testbed's data (research/testbed/remote/setup.sh). Prints the results; run it on two machines before quoting one.
set -e
cd "$(dirname "$0")/../../testbed"
export TESTBED_DATA=/home/claude/work/testbed-data OPENBLAS_NUM_THREADS=1
E=../campaign/evaluations B=$TESTBED_DATA/build F="-std=c++17 -O3 -march=native -mprefer-vector-width=512"
make -s
python3 $E/own.py make tran_chain_10k logic_10k ring_10k sram_10k logic_1k > /dev/null
g++ $F -o $B/wake_time $E/wake_time.cpp engine/circuit.cpp
g++ $F -o $B/pack_time $E/pack_time.cpp engine/circuit.cpp
g++ $F -fopenmp-simd -fno-math-errno -o $B/lossy $E/lossy.cpp
g++ -std=c++17 -O3 -march=native -ffp-contract=off -shared -fPIC -o $B/libmismatch.so $E/mismatch.cpp engine/device.cpp $TESTBED_DATA/model/libmodel.so -Wl,-rpath,$TESTBED_DATA/model
lscpu | grep "Model name"
for case in tran_chain_10k logic_1k logic_10k ring_10k sram_10k; do
  for trust in 0 1; do
    $B/testbed tran $case ideas=cA11-latency trust=$trust trace=/tmp/trace data=$TESTBED_DATA > /dev/null
    taskset -c 2 $B/wake_time $TESTBED_DATA/cases/$case.txt /tmp/trace $trust 7
    taskset -c 2 $B/pack_time $TESTBED_DATA/cases/$case.txt /tmp/trace
  done
done
for n in 100 1000 3000; do taskset -c 2 $B/lossy $n 7; done
taskset -c 2 python3 $E/tangents.py
