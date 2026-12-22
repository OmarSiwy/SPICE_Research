#!/bin/bash
# Builds the timed loops into <folder> from the testbed's model folder ($MODEL: bsim4va.zig, contract/, the kernels).
#   loops.sh <folder>       then: evaluate_loop <folder>/cards.txt split 9 100 1000 10000, under timed.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../../.." && pwd)
model=${MODEL:-/home/claude/work/testbed-data/model}; mkdir -p "$1"; cd "$1"
if [ ! -d "$model" ]; then                                  # a machine without the testbed's: from the core's own build there
  model=$PWD/model; mkdir -p "$model"; cp "$root/src/vera/abi.zig" "$model"; cp -r "$root/src/vera" "$model/vera"
  lib=$(ls -d "$root"/zig-pkg/vera-*/lib ~/.cache/zig/p/vera-*/lib 2>/dev/null | head -1); cp -r "$lib" "$model/contract"
  find_one() { grep -ls "$1" "$root"/.zig-cache/o/*/bsim4va.zig | head -1; }
  cp "$(find_one 'constant_count = 259;')" "$model/kernel_folded.zig"; cp "$(find_one 'constant_count = 355;')" "$model/kernel_flags.zig"
  cp "$(grep -Ls 'a straight-line kernel' "$root"/.zig-cache/o/*/bsim4va.zig | xargs ls -S | head -1)" "$model/bsim4va.zig"
fi
cp "$model"/{bsim4va,kernel_folded,kernel_flags,abi}.zig . ; cp -r "$model/contract" "$model/vera" .
cp "$root/research/testbed/model/lib.zig" "$here/kernels.zig" .
python3 - "$root" <<'P'
import re, sys
text = open("kernel_folded.zig").read()
head, body = text.split("pub fn Kernel(comptime W: usize) type {", 1)
constant = r"L\.con\(k\[(\d+)\]\)"
lane = re.sub(constant, r"L.load(&k[\1], 0)", body).replace("k: *const [constant_count]f64", "k: *const [constant_count][W]f64")
two = re.sub(constant, r"k.con(\1)", body).replace("k: *const [constant_count]f64", "k: Two")
two = two.replace("const L = contract.Straight(W);", """const L = contract.Straight(W);
        /// Two cards in one vector: lane `j` has card `b`'s constant where `who[j]`.
        pub const Two = struct { a: *const [constant_count]f64, b: *const [constant_count]f64, who: @Vector(W, bool),
            inline fn con(k: Two, comptime i: usize) L.V { return @select(f64, k.who, @as(L.V, @splat(k.b[i])), @as(L.V, @splat(k.a[i]))); } };""", 1)
for name, made in (("lane", lane), ("two", two)):
    assert "k[" not in made.replace("L.load(&k[", "").replace("k.b[", "").replace("k.a[", ""), name
    open(f"kernel_{name}.zig", "w").write(head + "pub fn Kernel(comptime W: usize) type {" + made)
sys.path.insert(0, sys.argv[1] + "/research/vs-ngspice"); sys.dont_write_bytecode = True
import compare
with open("cards.txt", "w") as out:
    for card in ("nch", "pch"):
        print("card", card, file=out)
        for name, value in [*compare.card(card)[1], *compare.GEOMETRY[card].items()]: print(name, repr(value), file=out)
P
python3 -m ziglang build-lib -static -OReleaseFast -fstrip -j1 -lc -fPIC \
  --dep contract --dep vera_abi --dep generated --dep kernel_folded --dep kernel_flags --dep kernel_lane --dep kernel_two -Mroot=kernels.zig \
  -Mcontract=contract/contract.zig -Mvera_abi=abi.zig --dep contract -Mgenerated=bsim4va.zig \
  --dep contract -Mkernel_folded=kernel_folded.zig --dep contract -Mkernel_flags=kernel_flags.zig \
  --dep contract -Mkernel_lane=kernel_lane.zig --dep contract -Mkernel_two=kernel_two.zig --cache-dir cache -femit-bin=libkernels.a
flags="-std=c++20 -O3 -march=native -mprefer-vector-width=512 -Wall -Wno-psabi"
g++ $flags "$here/evaluate_loop.cpp" libkernels.a -o evaluate_loop
[ ! -f "$here/block_loop.cpp" ] || g++ $flags "$here/block_loop.cpp" -o block_loop
