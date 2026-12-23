#!/bin/bash
# The regions on real cores, which our own machine (two threads of one core) cannot show: on one of GitHub's runners,
# started by build/remote.sh from research/testbed. A runner is shared: only what stands side by side means anything.
#   cores.sh <pairs> <old commit> <regions> <case>... [<plan field>=<value>...]
# A pin such as bypass=budget goes to both builds, and the assembly by itself, which knows no plan, is then left out.
# The old and the new tree are built alike; each worker gets a core of its own, then all threads.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd)
pairs=$1 old=$2 regions=$3; shift 3
cases=() pins=(); for word in "$@"; do case $word in *=*) pins+=("$word") ;; *) cases+=("$word") ;; esac; done; set -- "${cases[@]}"
lscpu | grep -E "Model name|^CPU\(s\)|Thread|L2|L3"
driver() {
  (cd "$1/research/vs-ngspice" && python3 -m ziglang build --cache-dir "$root/.zig-cache" -j4 -Drelease -Dprobe=true --prefix "$2") > /tmp/build.log 2>&1 || { tail -40 /tmp/build.log; exit 1; }
}
git -C "$root" cat-file -e "$old" 2> /dev/null || git -C "$root" fetch -q --depth 1 origin "$old"
mkdir -p /tmp/old; git -C "$root" archive "$old" | tar -x -C /tmp/old
driver /tmp/old /tmp/old/made; driver "$root" /tmp/new
# A layout is made on the runner (deck, settled start, ngspice's run); the rest are the testbed's.
plain=(); layouts=()
for name in "$@"; do case $name in digital_pll | caravel_clocking) layouts+=("$name") ;; *) plain+=("$name") ;; esac; done
[ ${#plain[@]} = 0 ] || python3 "$here/runs.py" decks /tmp/decks "${plain[@]}"
if [ ${#layouts[@]} != 0 ]; then
  bash "$root/research/campaign/iterations/layout_cases.sh" "${layouts[@]}" > /tmp/layouts.log 2>&1 || { tail -40 /tmp/layouts.log; exit 1; }
  mkdir -p /tmp/decks; python3 -I "$here/../held/decks.py" /tmp/decks "${layouts[@]}"
fi
# The first thread of every core.
cores=$(lscpu -p=CPU,CORE | grep -v '^#' | awk -F, '!seen[$2]++ {print $1}' | paste -sd,)
count=$(tr , '\n' <<< "$cores" | wc -l)
echo "cores $cores"
decks=(); for name in "$@"; do decks+=("/tmp/decks/$name.txt"); done
taskset -c "$cores" python3 "$here/regions.py" "$pairs" "$(seq -s, 1 "$count")" /tmp/old/made/bin/vs-driver /tmp/new/bin/vs-driver "$regions" "${decks[@]}" "${pins[@]}"
[ ${#pins[@]} = 0 ] || exit 0
# The assembly by itself, on a stage no worker writes between two of them: what the split alone gains; and the passes
# over the step's charges. The old tree is timed by the new one's driver.
cp "$here"/*.zig "$here"/build.zig.zon /tmp/old/research/assembly/
for tree in /tmp/old "$root"; do
  (cd "$tree/research/assembly" && python3 -m ziglang build --cache-dir "$root/.zig-cache" -j4 -Doptimize=ReleaseFast --prefix /tmp/alone) > /tmp/build.log 2>&1 || { tail -40 /tmp/build.log; continue; }
  echo "$tree"
  for round in 1 2 3; do for workers in $(seq 1 "$count"); do
    taskset -c "$cores" /tmp/alone/bin/assembly-driver "${decks[@]}" rounds=41 "workers=$workers" 2>&1 | grep " reduced:"
    taskset -c "$cores" /tmp/alone/bin/assembly-driver "${decks[@]}" passes=41 "workers=$workers" 2>&1
  done; done
done
