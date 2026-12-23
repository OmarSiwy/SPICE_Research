#!/bin/bash
# Every unknown's bytes of this tree against another commit's, on a runner (build/remote.sh starts it from research/testbed): bytes.sh <commit>
# window-memory's hash of the whole answer, with replay and without, on one, two and three workers and at two widths.
set -eEuo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd); decks=/tmp/decks
prepare() {
  mkdir -p "$decks" "$root/zig-pkg"
  git -C "$root" fetch -q --depth 1 origin "$1"; git -C "$root" worktree add -q /tmp/old "$1"; mkdir -p /tmp/old/zig-pkg
  for tree in "$root" /tmp/old; do (cd "$tree/research/window" && python3 -m ziglang build --cache-dir "$tree/.zig-cache" -j4 -Doptimize=ReleaseFast); done
  python3 -B "$here/../window/kill_line.py" decks "$decks"
  bash "$root/research/campaign/iterations/layout_cases.sh" digital_pll caravel_clocking
  python3 -I "$here/../held/decks.py" "$decks" digital_pll caravel_clocking
}
trap 'tail -60 /tmp/bytes.log >&3' ERR; exec 3>&1 4>&2 > /tmp/bytes.log 2>&1; prepare "$@"; exec >&3 2>&4; trap - ERR
differ=0; runs=0
for case in ring_100 logic_100 sampler_100 sram_100 tran_post_200 ring_1k logic_1k sram_1k sampler_1k logic_1k_rc tran_chain_10k logic_10k sram_10k ring_10k digital_pll caravel_clocking; do
  [ -e "$decks/$case.txt" ] || { echo "no deck $case"; continue; }
  for pins in "bypass=budget" "bypass=none" "bypass=budget workers=2" "bypass=none workers=3" "bypass=budget lane_width=w1" "bypass=none lane_width=w8"; do
    a=$("$root/research/window/zig-out/bin/window-memory" "$decks/$case.txt" repeats=1 $pins | cut -d' ' -f4-); b=$(/tmp/old/research/window/zig-out/bin/window-memory "$decks/$case.txt" repeats=1 $pins | cut -d' ' -f4-)
    runs=$((runs + 1)); [ "$a" = "$b" ] || { differ=$((differ + 1)); echo "DIFFER $case $pins | $a | $b"; }
  done
done
echo "$runs runs, $differ differ"; [ "$differ" = 0 ]
