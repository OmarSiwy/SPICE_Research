#!/bin/sh
# Interleaved A/B/C timing of `zig build test` after a unique core edit:
# for each round, each revision's build.zig, build/modules.zon and tests/
# are checked out over the worktree, a unique edit is appended to
# src/base/core/root.zig, and `zig build test` is timed. HEAD's files come back
# at the end. Usage (from the worktree root): q8_ab.sh ROUNDS PREFIX REV...
rounds=$1; prefix=$2; shift 2
for round in $(seq 1 $rounds); do
  for rev in "$@"; do
    git checkout -q $rev -- build.zig build/modules.zon tests
    cp src/base/core/root.zig /tmp/core_root_backup.zig
    echo "// unique edit $(date +%s%N)" >> src/base/core/root.zig
    load=$(cut -d' ' -f1-3 /proc/loadavg)
    start=$(date +%s.%N)
    python3 -m ziglang build test --summary all > ${prefix}_${rev}_$round.log 2>&1
    status=$?
    end=$(date +%s.%N)
    cp /tmp/core_root_backup.zig src/base/core/root.zig
    echo "$rev round $round exit $status wall $(echo "$end - $start" | bc) load $load" | tee -a ${prefix}.times
  done
done
git checkout -q HEAD -- build.zig build/modules.zon tests
