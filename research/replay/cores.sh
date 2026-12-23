#!/bin/bash
# cores.py on one of GitHub's runners, which has two real cores (build/remote.sh starts it from research/testbed):
#   ../replay/cores.sh <cores.py's arguments, a case first>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd)
{
  mkdir -p /tmp/decks "$root/zig-pkg"
  python3 -B "$here/../window/kill_line.py" decks /tmp/decks
  case "$*" in *digital_pll*|*caravel_clocking*)
    bash "$root/research/campaign/iterations/layout_cases.sh" digital_pll caravel_clocking
    python3 -I "$here/../held/decks.py" /tmp/decks digital_pll caravel_clocking ;;
  esac
  (cd "$root/research/vs-ngspice" && python3 -m ziglang build --cache-dir "$root/.zig-cache" -j4 -Drelease -Dprobe --prefix zig-out/release-probe)
} > /tmp/cores.log 2>&1 || { tail -60 /tmp/cores.log; exit 1; }
lscpu | grep -E "Model name|^CPU\(s\)|Thread|L2|L3"
python3 -B "$here/cores.py" "$root/research/vs-ngspice/zig-out/release-probe/bin/vs-driver" /tmp/decks "$@"
