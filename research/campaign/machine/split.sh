#!/bin/bash
# Where the evaluate region's time goes, per transistor, in the core itself: builds the driver of research/vs-ngspice
# with split.patch on top and runs it on one worker at every lane width, interleaved.
#   split.sh <repeats> <case>...      run in a clean clone: it patches the tree
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../../.." && pwd); repeats=$1; shift
cd "$root"; git apply "$here/split.patch"
cd research/vs-ngspice
[ -x out/bin/vs-driver ] || python3 -m ziglang build --cache-dir ../../.zig-cache -Drelease -Dprobe=true --prefix out >&2
python3 - "$@" <<'P'
import sys; sys.path.insert(0, "."); import compare
for name in sys.argv[1:]: open("/tmp/" + name, "w").write(compare.CASES[name]().core_text())
P
for r in $(seq "$repeats"); do for c in "$@"; do for w in none w8 w4 w2; do
  p=""; [ $w = none ] || p=lane_width=$w
  taskset -c 0 out/bin/vs-driver /tmp/$c /tmp/a.$c.$w workers=1 repeats=2 $p 2> /tmp/s
  # case, width, repeat, ns of the second run, ticks of it, the sixteen counters
  echo "SPLIT $c $w $r $(awk '/^run_ns/{print $3}' /tmp/a.$c.$w) $(tail -1 /tmp/s | tr -d '{},')"
  [ "$r" = 1 ] && grep -E '^(parse_ns|build_ns|region|steps|status)' /tmp/a.$c.$w | sed "s/^/ANSWER $c $w /" || true
done; done; done
for c in "$@"; do grep -i -m3 "width" /tmp/a.$c.none | sed "s/^/PLAN $c /"; for w in w8 w4 w2; do
  cmp <(grep '^row' /tmp/a.$c.none) <(grep '^row' /tmp/a.$c.$w) && echo "SAME $c none $w"; done; done
