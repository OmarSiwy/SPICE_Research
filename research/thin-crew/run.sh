#!/bin/bash
# crew.zig on one of GitHub's runners, two real cores (build/remote.sh starts it from research/testbed):
#   ../thin-crew/run.sh <case> ...
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd)
(cd "$here" && python3 -m ziglang build --cache-dir "$root/.zig-cache" -j4) > /tmp/crew.log 2>&1 || { tail -60 /tmp/crew.log; exit 1; }
lscpu | grep -E "Model name|^CPU\(s\)|Thread|L2|L3"
cores=$(for cpu in /sys/devices/system/cpu/cpu[0-9]*; do cut -d, -f1 "$cpu/topology/thread_siblings_list" | cut -d- -f1; done | sort -un | head -2 | paste -sd,)
mkdir -p /tmp/crew
for case in "$@"; do
  python3 -c "import sys; sys.dont_write_bytecode = True; sys.path.insert(0, '$root/research/assembly'); import runs; runs.write('$case', '/tmp/crew')"
  for turn in 1 2 3; do taskset -c "$cores" "$here/zig-out/bin/thin-crew" "/tmp/crew/$case.txt" 2>&1; done
done
