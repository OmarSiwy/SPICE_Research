#!/bin/sh
# Times `zig build test [ARGS]` after a unique edit to src/base/core/root.zig,
# K times, restoring the file after each run; then once more with no edit
# (warm). Each run's --summary all log and wall seconds go under PREFIX.
# Usage (from the worktree root): test_edit_timing.sh PREFIX K [zig build args...]
prefix=$1; k=$2; shift 2
for i in $(seq 1 $k); do
  cp src/base/core/root.zig /tmp/core_root_backup.zig
  echo "// unique edit $(date +%s%N)" >> src/base/core/root.zig
  load=$(cut -d' ' -f1-3 /proc/loadavg)
  start=$(date +%s.%N)
  python3 -m ziglang build test --summary all "$@" > ${prefix}_edit$i.log 2>&1
  status=$?
  end=$(date +%s.%N)
  cp /tmp/core_root_backup.zig src/base/core/root.zig
  echo "edit $i exit $status wall $(echo "$end - $start" | bc) load $load" | tee -a ${prefix}.times
done
start=$(date +%s.%N)
python3 -m ziglang build test --summary all "$@" > ${prefix}_warm.log 2>&1
status=$?
end=$(date +%s.%N)
echo "warm exit $status wall $(echo "$end - $start" | bc)" | tee -a ${prefix}.times
