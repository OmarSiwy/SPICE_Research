#!/bin/sh
# Builds pool_bench against a copy of src/base/exec/pool.zig. Run from the worktree root.
set -e
here=research/bottlenecks/pool
mkdir -p $here/out
cp src/base/exec/pool.zig $here/out/pool.zig
cp $here/pool_bench.zig $here/out/pool_bench.zig
python3 -m ziglang build-exe -OReleaseFast -Mroot=$here/out/pool_bench.zig -femit-bin=$here/out/pool_bench
