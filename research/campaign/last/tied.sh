#!/bin/bash
# cm-tied on a runner: the model from its public source, the two kernels tied.py makes of it, and tied.cpp's times
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../../.." && pwd); m=$here/../machine; cd "$root"
bash research/testbed/model/public.sh /tmp/model 2>&1 | tail -3; export MODEL=/tmp/model; [ -e /tmp/model/contract ] || ln -s vera-src/lib /tmp/model/contract
bash "$m/loops.sh" /tmp/loops 2>&1 | tail -5; cd /tmp/loops
python3 "$m/tied.py" kernel_folded.zig kernel_tied.zig; cp "$here/tied.zig" tied_root.zig
python3 -m ziglang build-obj -OReleaseFast -fstrip -lc --dep kernel_folded --dep kernel_tied -Mroot=tied_root.zig -Mcontract=contract/contract.zig --dep contract -Mkernel_folded=kernel_folded.zig --dep contract -Mkernel_tied=kernel_tied.zig --cache-dir cache -femit-bin=tied_made.o
g++ -std=c++20 -O3 -march=native -mprefer-vector-width=512 -Wall -Wno-psabi "$here/tied.cpp" tied_made.o libkernels.a -o tied
lscpu | grep 'Model name'; for r in 1 2; do taskset -c 0 ./tied cards.txt 15; done
