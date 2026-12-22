#!/bin/bash
# Builds the timed loops into <folder> from the testbed's model folder ($MODEL: bsim4va.zig, contract/, the kernels).
#   loops.sh <folder>       then: evaluate_loop <folder>/cards.txt split 9 100 1000 10000, under timed.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../../.." && pwd)
model=${MODEL:-/home/claude/work/testbed-data/model}; mkdir -p "$1"; cd "$1"
cp "$model"/{bsim4va,kernel_folded,kernel_flags,abi}.zig . ; cp -rL "$model/contract" "$model/vera" .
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
for k in 2 3 4 8; do python3 "$here/divide.py" kernel_folded.zig kernel_shared$k.zig shared $k; done; python3 "$here/divide.py" kernel_folded.zig kernel_seed.zig seed
variants=(shared2 shared3 shared4 shared8 seed)
(cd "$root/research/vs-ngspice" && python3 -c "
import sys, compare
for name in ('logic_1k', 'logic_10k', 'tran_chain_10k'): open(sys.argv[1] + '/' + name, 'w').write(compare.CASES[name]().core_text())" "$OLDPWD")
python3 -m ziglang build-lib -static -OReleaseFast -fstrip -j1 -lc -fPIC \
  --dep contract --dep vera_abi --dep generated --dep kernel_folded --dep kernel_flags --dep kernel_lane --dep kernel_two $(printf -- '--dep kernel_%s ' "${variants[@]}") -Mroot=kernels.zig \
  -Mcontract=contract/contract.zig -Mvera_abi=abi.zig --dep contract -Mgenerated=bsim4va.zig \
  --dep contract -Mkernel_folded=kernel_folded.zig --dep contract -Mkernel_flags=kernel_flags.zig \
  --dep contract -Mkernel_lane=kernel_lane.zig --dep contract -Mkernel_two=kernel_two.zig $(for v in "${variants[@]}"; do echo "--dep contract -Mkernel_$v=kernel_$v.zig"; done) --cache-dir cache -femit-bin=libkernels.a
flags="-std=c++20 -O3 -march=native -mprefer-vector-width=512 -Wall -Wno-psabi"
g++ $flags "$here/evaluate_loop.cpp" libkernels.a -o evaluate_loop
[ ! -f "$here/block_loop.cpp" ] || g++ $flags "$here/block_loop.cpp" -o block_loop
g++ $flags "$here/visit_loop.cpp" "$root"/research/testbed/engine/{circuit,device}.cpp libkernels.a -o visit_loop
g++ $flags "$here/kernel_loop.cpp" libkernels.a -o kernel_loop
