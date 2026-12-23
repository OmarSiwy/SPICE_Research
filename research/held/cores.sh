#!/bin/bash
# cores.py on one of GitHub's runners, which has two real cores (build/remote.sh starts it from research/testbed):
#   ../held/cores.sh <the whole hash of the commit before> <cores.py's arguments>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd)
before=$1; shift
{
  mkdir -p /tmp/decks /tmp/before
  for layout in digital_pll caravel_clocking; do case " $* " in *" $layout "*)
    bash "$root/research/campaign/iterations/layout_cases.sh" $layout; python3 -I "$here/decks.py" /tmp/decks $layout ;;
  esac; done
  git -C "$root" cat-file -e "$before^{commit}" 2> /dev/null || git -C "$root" fetch -q --depth 1 origin "$before"
  git -C "$root" archive "$before" | tar -x -C /tmp/before
  for tree in "$root" /tmp/before; do
    (cd "$tree/research/vs-ngspice" && python3 -m ziglang build --cache-dir "$tree/.zig-cache" -j4 -Drelease -Dprobe --prefix zig-out/release-probe)
  done
} > /tmp/cores.log 2>&1 || { tail -60 /tmp/cores.log; exit 1; }
drivers="$root/research/vs-ngspice/zig-out/release-probe/bin/vs-driver /tmp/before/research/vs-ngspice/zig-out/release-probe/bin/vs-driver"
lscpu | grep -E "Model name|^CPU\(s\)|Thread|L2|L3"
python3 "$here/cores.py" $drivers decks=/tmp/decks "$@"
