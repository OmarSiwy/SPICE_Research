#!/bin/bash
# Scratch, not to be merged: the held solver alone on recorded systems, variants side by side, on two real cores.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../../.." && pwd)
{
  (cd "$root/research/vs-ngspice" && python3 -m ziglang build -j4 -Drelease --prefix zig-out/release)
  mkdir -p /tmp/gom; tar xzf ~/.cache/zig/p/gompute-1.4.0-*.tar.gz -C /tmp/gom
  build() { # <tree> <out>
    G=$(ls -d /tmp/gom/gompute*); A=(-OReleaseFast); cd "$1"
    python3 -m ziglang build-exe "${A[@]}" --dep core --dep exec --dep solver -Mroot=$here/bench.zig "${A[@]}" --dep core --dep exec --dep events -Msolver=src/solver/root.zig "${A[@]}" -Mcore=src/core/root.zig "${A[@]}" --dep core --dep gompute -Mexec=src/exec/root.zig "${A[@]}" --dep core -Mevents=src/events/root.zig "${A[@]}" --dep gompute_kernels -Mgompute=$G/src/root.zig -Mgompute_kernels=$here/gk.zig -lc -femit-bin=$2
  }
  t=/tmp/v_base; mkdir -p $t; cp -r "$root/src" $t/
  sed -i 's/^const nodes = @import/pub const nodes = @import/' $t/src/solver/linear/held/root.zig; cd $t; G=$(ls -d /tmp/gom/gompute*); A=(-OReleaseFast)
  python3 -m ziglang build-exe "${A[@]}" --dep exec -Mroot=$here/ping.zig "${A[@]}" -Mcore=src/core/root.zig "${A[@]}" --dep core --dep gompute -Mexec=src/exec/root.zig "${A[@]}" --dep gompute_kernels -Mgompute=$G/src/root.zig -Mgompute_kernels=$here/gk.zig -lc -femit-bin=/tmp/ping
} > /tmp/lab.log 2>&1 || { tail -60 /tmp/lab.log; exit 1; }
lscpu | grep -E "Model name|^CPU\(s\)|Thread|L2|L3"
two=$(python3 -c "import sys; sys.path.insert(0,'$root/research/held'); import cores; f,l=cores.real_cores(); print(','.join(map(str,(f+l)[:2])))")
taskset -c $two /tmp/ping 2>&1; taskset -c $two /tmp/ping 2>&1
