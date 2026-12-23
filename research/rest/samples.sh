#!/bin/bash
# Where step control's time goes, by sampled function, on a runner (build/remote.sh starts it from research/testbed): samples.sh
set -eEuo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd); decks=/tmp/decks
prepare() {
  mkdir -p "$decks" "$root/zig-pkg"
  (cd "$root/research/window" && python3 -m ziglang build --cache-dir "$root/.zig-cache" -j4 -Doptimize=ReleaseFast)
  bash "$root/research/campaign/iterations/layout_cases.sh" digital_pll caravel_clocking
  bash "$root/research/campaign/matrix/in_use_cases.sh"
  python3 -I "$here/../held/decks.py" "$decks" digital_pll_use
}
trap 'tail -60 /tmp/samples.log >&3' ERR; exec 3>&1 4>&2 > /tmp/samples.log 2>&1; prepare; exec >&3 2>&4; trap - ERR
MOST=45 DECKS=$decks REPEATS=6 bash "$here/../replay/profile.sh" "$root/research/window/zig-out/bin/window-memory" digital_pll_use | grep -v "^   \|replay.Task.evaluate" | cut -c1-2500
