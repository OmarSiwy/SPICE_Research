#!/bin/sh
# Whether `zig build STEP --watch -fincremental` rebuilds a core edit, and
# how long it takes: starts the watch, waits for its first build summary,
# then appends a unique comment to src/base/core/root.zig K times, each time
# timing until the next summary; restores the file and stops the watch.
# Stops early, killing the watch, when MemAvailable drops under GUARD_MB.
# Usage (from the worktree root): incremental_probe.sh LOG K GUARD_MB STEP [args...]
log=$1; k=$2; guard=$3; shift 3
cp src/base/core/root.zig /tmp/core_root_incremental.zig
python3 -m ziglang build "$@" --watch -fincremental > $log 2>&1 &
watch_pid=$!
summaries() { grep -c 'Build Summary' $log; }
wait_for() {
  want=$1; start=$(date +%s.%N)
  while [ "$(summaries)" -lt "$want" ]; do
    sleep 0.5
    avail=$(awk '/MemAvailable/ {print int($2/1024)}' /proc/meminfo)
    if [ "$avail" -lt "$guard" ]; then echo "guard: MemAvailable ${avail} MB"; return 1; fi
    if ! kill -0 $watch_pid 2>/dev/null; then echo "watch exited"; return 1; fi
  done
  echo "$(echo "$(date +%s.%N) - $start" | bc)"
}
echo "first build: $(wait_for 1) s; rss $(ps -o rss= --ppid $watch_pid | awk '{s+=$1} END {print int(s/1024)}') MB in children"
for i in $(seq 1 $k); do
  echo "// incremental edit $(date +%s%N)" >> src/base/core/root.zig
  echo "edit $i: $(wait_for $((i + 1))) s; avail $(awk '/MemAvailable/ {print int($2/1024)}' /proc/meminfo) MB"
done
cp /tmp/core_root_incremental.zig src/base/core/root.zig
pkill -P $watch_pid; kill $watch_pid 2>/dev/null; sleep 1
