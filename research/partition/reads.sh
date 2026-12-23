#!/bin/bash
# The test on who wrote the cells, and line A's number, on one of GitHub's runners (build/remote.sh starts it from research/testbed):
#   ../partition/reads.sh [<case>...]            the layouts by default
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd); decks=/tmp/decks
[ $# -gt 0 ] || set -- digital_pll caravel_clocking
{
  mkdir -p "$decks" "$root/zig-pkg"
  (cd "$here" && python3 -m ziglang build --cache-dir "$root/.zig-cache" -j4 -Doptimize=ReleaseFast)
  (cd "$root/research/vs-ngspice" && python3 -m ziglang build --cache-dir "$root/.zig-cache" -j4 -Drelease -Dprobe --prefix zig-out/release-probe)
  python3 -B "$here/../window/kill_line.py" decks "$decks"
  case "$*" in *digital_pll*|*caravel_clocking*)
    bash "$root/research/campaign/iterations/layout_cases.sh" digital_pll caravel_clocking
    python3 -I "$here/../held/decks.py" "$decks" digital_pll caravel_clocking ;;
  esac
} > /tmp/reads.log 2>&1 || { tail -60 /tmp/reads.log; exit 1; }
lscpu | grep -E "Model name|^CPU\(s\)|Thread|L2|L3"
status=0
python3 -B "$here/reads.py" "$here/zig-out/bin/partition-reads" "$decks" "$@" || status=$?
echo "exit of the line: $status"
python3 -B "$here/../replay/cores.py" "$root/research/vs-ngspice/zig-out/release-probe/bin/vs-driver" "$decks" turns=9 "$@"
