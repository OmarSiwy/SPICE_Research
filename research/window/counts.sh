#!/bin/bash
# The window's counts, its bytes across workers and its accuracy, on any machine (no time is taken); a remote job's command:
#   research/window/counts.sh <case>...
# Per case and width (1, 4, 8, 16): steps, iterations, rounds; the answer on 2, 3 and 4 workers against one worker's,
# byte for byte; then reference.py's judgement of widths 1, 4, 8 and 16 against ngspice's fine run.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd); work=$(mktemp -d); mkdir -p "$root/zig-pkg"
cd "$root/research/vs-ngspice"
python3 -m ziglang build --cache-dir ../../.zig-cache -Doptimize=ReleaseFast --prefix "$work/driver" > "$work/log" 2>&1 || { tail -30 "$work/log" | cut -c1-400; exit 3; }
driver=$work/driver/bin/vs-driver; python3 -B "$here/kill_line.py" decks "$work/decks"
answer() { grep -E '^(status|steps|row)' "$1" | sha256sum; }
for case in "$@"; do
  for width in 1 4 8 16; do
    "$driver" "$work/decks/$case.txt" "$work/one" workers=1 repeats=1 window=$width
    same=yes; for workers in 2 3 4; do
      "$driver" "$work/decks/$case.txt" "$work/many" workers=$workers repeats=1 window=$width
      [ "$(answer "$work/one")" = "$(answer "$work/many")" ] || same="no, $workers workers"
    done
    echo "$case window $width: $(grep -E '^status' "$work/one") $(grep -E '^steps' "$work/one") | same on 2 to 4 workers: $same"
  done
done
for width in 1 4 8 16; do printf '#!/bin/bash\nexec %s "$@" window=%s\n' "$driver" $width > "$work/w$width"; chmod +x "$work/w$width"; done
python3 -B reference.py w1="$work/w1" w4="$work/w4" w8="$work/w8" w16="$work/w16" "$@" | cut -c1-260
