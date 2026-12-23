#!/bin/bash
# Step 0 on one of GitHub's runners (build/remote.sh starts it from research/testbed): ../partition/count.sh
# The core with woken.patch on top, in this clone; the layouts and their decks in use made as their own scripts do.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd); decks=/tmp/decks; out=/tmp/parts
layouts="digital_pll caravel_clocking digital_pll_use caravel_clocking_use"
cases="$layouts logic_10k sram_10k ring_10k tran_chain_10k"
{
  mkdir -p "$decks" "$out" "$root/zig-pkg"
  (cd "$root" && git apply "$here/woken.patch")
  (cd "$here" && python3 -m ziglang build --cache-dir "$root/.zig-cache" -j4 -Dcount -Doptimize=ReleaseFast)
  python3 -B "$here/../window/kill_line.py" decks "$decks"
  bash "$root/research/campaign/iterations/layout_cases.sh" digital_pll caravel_clocking
  bash "$root/research/campaign/matrix/in_use_cases.sh"
  python3 -I "$here/../held/decks.py" "$decks" $layouts
} > /tmp/count.log 2>&1 || { tail -60 /tmp/count.log; exit 1; }
for case in $cases; do echo "$case $("$here/zig-out/bin/partition-count" "$decks/$case.txt" "$out/$case")"; done
echo; python3 -B "$here/judge.py" "$out" $cases
