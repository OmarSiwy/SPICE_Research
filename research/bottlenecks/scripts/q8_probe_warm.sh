#!/bin/sh
# Per revision: `zig build test -Dprobe` after a unique core edit, then
# `zig build test` twice with no edit, timing the second (warm). Restores
# HEAD's build.zig, build/modules.zon and tests/ at the end.
# Usage (from the worktree root): q8_probe_warm.sh PREFIX REV...
prefix=$1; shift
for rev in "$@"; do
  git checkout -q $rev -- build.zig build/modules.zon tests
  cp src/base/core/root.zig /tmp/core_root_backup.zig
  echo "// unique edit $(date +%s%N)" >> src/base/core/root.zig
  load=$(cut -d' ' -f1-3 /proc/loadavg)
  start=$(date +%s.%N)
  python3 -m ziglang build test -Dprobe --summary all > ${prefix}_${rev}_probe.log 2>&1
  status=$?
  end=$(date +%s.%N)
  cp /tmp/core_root_backup.zig src/base/core/root.zig
  echo "$rev probe-in after edit exit $status wall $(echo "$end - $start" | bc) load $load" | tee -a ${prefix}.times
  python3 -m ziglang build test > /dev/null 2>&1
  start=$(date +%s.%N)
  python3 -m ziglang build test --summary all > ${prefix}_${rev}_warm.log 2>&1
  status=$?
  end=$(date +%s.%N)
  echo "$rev warm exit $status wall $(echo "$end - $start" | bc)" | tee -a ${prefix}.times
done
git checkout -q HEAD -- build.zig build/modules.zon tests
