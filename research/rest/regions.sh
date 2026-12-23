#!/bin/bash
# regions.py on the layouts, old decks and decks in use, on one of GitHub's runners (build/remote.sh starts it from research/testbed).
set -eEuo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd); decks=/tmp/decks
layouts="digital_pll digital_pll_use caravel_clocking caravel_clocking_use"
prepare() {
  mkdir -p "$decks" "$root/zig-pkg"
  (cd "$root/research/vs-ngspice" && python3 -m ziglang build --cache-dir "$root/.zig-cache" -j4 -Drelease -Dprobe --prefix zig-out/release-probe)
  python3 -B "$here/../window/kill_line.py" decks "$decks"
  bash "$root/research/campaign/iterations/layout_cases.sh" digital_pll caravel_clocking
  bash "$root/research/campaign/matrix/in_use_cases.sh"
  python3 -I "$here/../held/decks.py" "$decks" $layouts
}
trap 'tail -60 /tmp/regions.log >&3' ERR; exec 3>&1 4>&2 > /tmp/regions.log 2>&1; prepare; exec >&3 2>&4; trap - ERR
taskset -c 0 python3 -B "$here/regions.py" "$root/research/vs-ngspice/zig-out/release-probe/bin/vs-driver" "$decks" $layouts logic_10k
