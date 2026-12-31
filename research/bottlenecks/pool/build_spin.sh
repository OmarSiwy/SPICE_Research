#!/bin/sh
# Builds pool_bench_spin against src/base/exec/pool.zig as the spin commit had it
# (9c2599b, reverted: docs/DECISIONS.md A2). Run from the worktree root.
set -e
here=research/bottlenecks/pool
mkdir -p $here/out
git show 9c2599b:src/exec/pool.zig > $here/out/pool.zig
cp $here/pool_bench_spin.zig $here/out/pool_bench_spin.zig
python3 -m ziglang build-exe -OReleaseFast -Mroot=$here/out/pool_bench_spin.zig -femit-bin=$here/out/pool_bench_spin
