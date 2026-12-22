#!/bin/bash
# The window's kill line on a bare machine with real cores, from a clone of this repository to the verdict, one command:
#   research/window/real_cores.sh [<threads of the wide run>]
# Builds ngspice 45.2 (KLU, OpenMP) from its public source and the core's driver, writes the decks, then runs
# kill_line.py on 16 real cores: one CPU for each L2 cache, since a virtual machine of 32 CPUs is 16 cores and does not
# say so (seen on 22 Dec on an Intel 6975P-C and an EPYC 9655). With an argument it runs once more on that many threads,
# unpinned. Needs git, a C++ compiler, autotools, bison, flex, util-linux and `pip install ziglang==0.17.1`.
# Prints: the machine, its CPUs used, then kill_line.py's rows. Exit: kill_line.py's of the pinned run.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd); work=${WORK:-$(mktemp -d)}
t0=$(date +%s); say() { echo "[$(($(date +%s) - t0)) s] $*"; }
git -C "$root" log --oneline -1; lscpu | grep -E "Model name|^CPU\(s\)|L2|L3|NUMA node\(s\)"
ngspice() {
  git clone -q https://github.com/ngspice/ngspice "$work/source" && git -C "$work/source" checkout -q 724dc77   # the tag ngspice-45.2
  (cd "$work/source" && ./autogen.sh) && mkdir "$work/build" && cd "$work/build" &&
    ../source/configure --prefix="$work/ng" --disable-debug --without-x --with-readline=no --enable-klu --disable-xspice \
      --disable-cider --disable-osdi --enable-openmp && make -j"$(nproc)" && make install
}
ngspice > "$work/ngspice.log" 2>&1 & building=$!
mkdir -p "$root/zig-pkg"; cd "$root/research/vs-ngspice"
python3 -m ziglang build --cache-dir ../../.zig-cache -Drelease --prefix "$work/driver" > "$work/driver.log" 2>&1 || { tail -30 "$work/driver.log" | cut -c1-400; exit 3; }
say "driver built"; wait $building || { tail -20 "$work/ngspice.log"; exit 3; }; say "ngspice built"
cd "$here"; python3 -B kill_line.py decks "$work/decks"
cpus=$(for cpu in /sys/devices/system/cpu/cpu[0-9]*; do cat "$cpu/cache/index2/shared_cpu_list" 2>/dev/null || basename "$cpu" | tr -d cpu; done |
  sed 's/[,-].*//' | sort -un | head -16 | paste -sd,)
count=$(tr , '\n' <<< "$cpus" | wc -l); echo "pinned to one CPU an L2 cache: $cpus"
status=0
taskset -c "$cpus" python3 -B kill_line.py run "$work/driver/bin/vs-driver" "$work/decks" teams="$count" turns=5 ngspice="$work/ng/bin/ngspice" || status=$?
say "pinned run done"
[ $# -eq 0 ] || python3 -B kill_line.py run "$work/driver/bin/vs-driver" "$work/decks" teams="$1" turns=3 ngspice="$work/ng/bin/ngspice" || true
say done; exit $status
