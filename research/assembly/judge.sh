#!/bin/bash
# judge.py on one of GitHub's runners (build/remote.sh starts it from research/testbed). Counts and errors, no times.
#   ../assembly/judge.sh <old commit> [tight=<f>] <case>...
# Two programs: the old commit's, and this tree's with the transistors' blocks read in every circuit, also where the rule
# (`charge_flux_mna.Blocks.where_less`) would leave them out, so that no case is judged on what it does not do.
set -eEuo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd); decks=/tmp/decks; old=$1; shift
program() {
  mkdir -p "$1/zig-pkg"
  (cd "$1/research/window" && python3 -m ziglang build --cache-dir "$root/.zig-cache" -j4 -Doptimize=ReleaseFast --prefix "$2")
}
prepare() {
  mkdir -p "$decks" /tmp/old /tmp/new
  git -C "$root" cat-file -e "$old" 2> /dev/null || git -C "$root" fetch -q --depth 1 origin "$old"
  git -C "$root" archive "$old" | tar -x -C /tmp/old
  git -C "$root" archive HEAD | tar -x -C /tmp/new
  grep -q '\.where_less else \.never' /tmp/new/src/run/admission.zig
  sed -i 's/\.where_less else \.never/.always else .never/' /tmp/new/src/run/admission.zig
  program /tmp/old /tmp/old/made; program /tmp/new /tmp/new/made
  case "$*" in *digital_pll* | *caravel*)
    bash "$root/research/campaign/iterations/layout_cases.sh" digital_pll caravel_clocking
    case "$*" in *_use*) bash "$root/research/campaign/matrix/in_use_cases.sh" ;; esac
    for name in "$@"; do case $name in digital_pll* | caravel*) python3 -I "$here/../held/decks.py" "$decks" "$name" ;; esac; done ;;
  esac
}
trap 'tail -60 /tmp/judge.log >&3' ERR; exec 3>&1 4>&2 > /tmp/judge.log 2>&1; prepare "$@"; exec >&3 2>&4; trap - ERR
python3 -B "$here/judge.py" /tmp/old/made/bin/window-added /tmp/new/made/bin/window-added "$decks" "$@"
