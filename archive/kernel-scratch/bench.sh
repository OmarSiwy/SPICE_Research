#!/bin/bash
# bench.sh <shape> <model>: kernel k_<shape>.zig against VerA's own evaluation
cd /home/claude/work/kernel-scratch
flock /home/claude/work/build/heavy.lock python3 -m ziglang build-exe -OReleaseFast --dep vera --dep vera_abi --dep shape --dep generated --dep kernel -Mroot=bench.zig --dep contract --dep vera_abi -Mvera=../cc-vera/src/vera/root.zig -Mvera_abi=../cc-vera/src/vera/abi.zig -Mshape=shape_$1/shape.zig --dep contract -Mgenerated=$2.zig --dep contract -Mkernel=k_$1.zig -Mcontract=../vera-fork/lib/contract.zig --name bench_$1 --cache-dir cache 2>&1 | grep -v "^ *\^" | head -${3:-40}
flock /home/claude/work/build/heavy.lock ./bench_$1
