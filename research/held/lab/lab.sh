#!/bin/bash
# Scratch, not to be merged: the held solver alone on recorded systems, variants side by side, on two real cores.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../../.." && pwd)
{
  bash "$root/research/campaign/iterations/layout_cases.sh" digital_pll
  mkdir -p /tmp/held /tmp/decks /tmp/dump; python3 -I "$root/research/held/decks.py" /tmp/decks digital_pll
  (cd "$root/research/held" && python3 -c "import pairs; print(pairs.runs.write('logic_10k', '/tmp/decks'))")
  git -C "$root" fetch -q --depth 1 origin 530d89948f9b17d7caf2f7cb00171580fabafb6e; git -C "$root" archive 530d89948f9b17d7caf2f7cb00171580fabafb6e | tar x -C /tmp/dump
  (cd /tmp/dump/research/vs-ngspice && python3 -m ziglang build -j4 -Drelease --prefix zig-out/release)
  for c in logic_10k digital_pll; do /tmp/dump/research/vs-ngspice/zig-out/release/bin/vs-driver /tmp/decks/$c.txt /tmp/a.out workers=1 repeats=1; mv /tmp/held/dump.bin /tmp/$c.bin; done
  mkdir -p /tmp/gom; tar xzf ~/.cache/zig/p/gompute-1.4.0-*.tar.gz -C /tmp/gom
  build() { # <tree> <out>
    G=$(ls -d /tmp/gom/gompute*); A=(-OReleaseFast); cd "$1"
    python3 -m ziglang build-exe "${A[@]}" --dep core --dep exec --dep solver -Mroot=$here/bench.zig "${A[@]}" --dep core --dep exec --dep events -Msolver=src/solver/root.zig "${A[@]}" -Mcore=src/core/root.zig "${A[@]}" --dep core --dep gompute -Mexec=src/exec/root.zig "${A[@]}" --dep core -Mevents=src/events/root.zig "${A[@]}" --dep gompute_kernels -Mgompute=$G/src/root.zig -Mgompute_kernels=$here/gk.zig -lc -femit-bin=$2
  }
  for v in before base fetch; do
    t=/tmp/v_$v; mkdir -p $t; cp -r "$root/src" $t/
    case $v in
      fetch) for f in crew nodes gcr; do cp $here/fetch/$f.zig.txt $t/src/solver/linear/held/$f.zig; done ;;
      before) git -C "$root" fetch -q --depth 1 origin 55a81d987639231bb232e235512130b89bf20e2b; rm -rf $t/src; git -C "$root" archive 55a81d987639231bb232e235512130b89bf20e2b src | tar x -C $t ;;
    esac
    sed -i 's/^const nodes = @import/pub const nodes = @import/' $t/src/solver/linear/held/root.zig
    build $t /tmp/b_$v
  done
  mkdir -p /tmp/v_trace; cp -r "$root/src" /tmp/v_trace/; python3 $here/mktrace.py /tmp/v_trace; build /tmp/v_trace /tmp/b_trace
} > /tmp/lab.log 2>&1 || { tail -60 /tmp/lab.log; exit 1; }
lscpu | grep -E "Model name|^CPU\(s\)|Thread|L2|L3"
two=$(python3 -c "import sys; sys.path.insert(0,'$root/research/held'); import cores; f,l=cores.real_cores(); print(','.join(map(str,(f+l)[:2])))")
for c in logic_10k digital_pll; do
  /tmp/b_base /tmp/$c.bin 1 1 16 1 2>&1 | grep remote
  for r in 1 2 3; do for v in before base fetch; do for w in 1 2; do echo "$c $v w$w $(taskset -c $two /tmp/b_$v /tmp/$c.bin $w $w 16 3 2>&1 | grep both)"; done; done; done
  for u in 1 2 4 8 16; do echo "$c trace u$u $(taskset -c $two /tmp/b_trace /tmp/$c.bin 1 $u 16 3 2>&1 | grep trace)"; done
done
