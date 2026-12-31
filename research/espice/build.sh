#!/usr/bin/env bash
# Compiles the drivers of this folder but ours (`zig build espice-driver -Doptimize=ReleaseFast`) into <out>.
# Usage: build.sh <ESpice clone> <zig 0.18.0-dev.349> <ngspice source> <out>
set -eu
here=$(cd "$(dirname "$0")" && pwd); espice=$1 zig=$2 klu=$3/src/maths/KLU out=$4; mkdir -p "$out"
compile() {
  (cd "$tree" && "$zig" build-exe -OReleaseFast -mcpu=native -lc -femit-bin="$out/theirs-$1" --cache-dir "$out/cache" \
    --dep core --dep build_options --dep gompute --dep bench_options -Mroot=src/solver/theirs.zig --dep build_options --dep gompute -Mcore=src/base/core/root.zig \
    -Mbuild_options="$out/build_options.zig" -Mgompute="$out/gompute.zig" -Mbench_options="$out/ways.zig")
}
for branch in main:9578555 development:a5364cd7; do
  name=${branch%:*} tree=$out/espice-${branch%:*}
  [ -e "$tree" ] || git -C "$espice" worktree add --detach "$tree" "${branch#*:}"
  cp "$here/theirs.zig" "$tree/src/solver/"
  echo 'pub const lu_instrument = false;' > "$out/build_options.zig"
  if [ $name = main ]; then ways='"main"'; else ways='"plain", "runs", "nd", "runs-nd"'; fi
  echo "pub const ways = .{ $ways };" > "$out/ways-$name.zig"
  echo 'pub const math = struct {};' > "$out/gompute.zig"
  cp "$out/ways-$name.zig" "$out/ways.zig"; compile $name
done
# Two of its small ideas taken out, to see what each is worth: the zeros its solve skips, and the scatter loop paired by hand.
tree=$out/espice-main; cp "$out/ways-main.zig" "$out/ways.zig"
sed -i 's/ *if (yk == 0) continue;//; s/ *if (zk == 0) continue;//' "$tree/src/solver/sparse_lu.zig"
compile noskip; git -C "$tree" checkout -q src/solver/sparse_lu.zig
python3 - "$tree/src/solver/lu_replay.zig" <<'P'
import sys
s = open(sys.argv[1]).read(); a = s.index("    var p = p0;\n    while (p + 1 < p1)"); b = s.index("\n}", a)
open(sys.argv[1], "w").write(s[:a] + "    for (idx[p0..p1], src[p0..p1]) |i, v| dst[i] -= v * f;" + s[b:])
P
compile unpaired; git -C "$tree" checkout -q src/solver/lu_replay.zig
mkdir -p "$out/include/ngspice" && : > "$out/include/ngspice/config.h"
(cd "$klu" && for f in *.c; do case $f in klusmp.c | klu_utils.c) ;; *)  echo "$f";; esac; done | xargs ${CC:-cc} -O3 -march=native -w -I. -I../../include -I"$out/include" -o "$out/klu" "$here/klu.c" -lm)
