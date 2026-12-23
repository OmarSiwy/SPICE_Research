#!/bin/bash
# unseen.py on one of GitHub's runners (build/remote.sh starts it from research/testbed): ../replay/unseen.sh <unseen.py's cases and tight=>
set -eEuo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd); decks=/tmp/decks
prepare() {
  mkdir -p "$decks" "$root/zig-pkg"
  (cd "$root" && python3 -m ziglang build window-added window-memory -Doptimize=ReleaseFast --prefix research/window/zig-out)
  case "$*" in *_use*)
    bash "$root/research/campaign/iterations/layout_cases.sh" digital_pll caravel_clocking
    bash "$root/research/campaign/matrix/in_use_cases.sh"
    python3 -I "$here/../held/decks.py" "$decks" digital_pll caravel_clocking digital_pll_use caravel_clocking_use ;;
  esac
  case "$*" in *c_chip*) python3 -B "$here/../round7/c_chip.py" ;; esac
}
trap 'tail -60 /tmp/unseen.log >&3' ERR; exec 3>&1 4>&2 > /tmp/unseen.log 2>&1; prepare "$@"; exec >&3 2>&4; trap - ERR
python3 -B "$here/unseen.py" "$here/../window/zig-out/bin/window-added" "$decks" "$@"
