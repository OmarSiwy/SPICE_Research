#!/bin/bash
# From public sources alone: VerA at the commit of its straight-line kernels, this repository's model, the shape beside
# this file. Leaves $1/bsim4.ptx and $1/libhost.so.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../../../.." && pwd); out=$1; mkdir -p "$out"; cd "$out"
zig="python3 -m ziglang"
git clone -q -b claude/straight-line-kernels https://github.com/Scouren/VerA vera && git -C vera checkout -q 591672b0
(cd vera && $zig build -Doptimize=fast -Dcpu=x86_64_v3)
vera/zig-out/bin/vera --expect-module=bsim4va --emit-zig --kernel "$here/bsim4_bench.shape" --allow=W0650 --allow=W0651 --allow=W0850 --color=never --display=drop \
  -I "$root/models" -o kernel.zig "$root/models/bsim4va.va"
sed -i 's/pub noinline fn/pub fn/' kernel.zig
modules="--dep kernel_folded -Mroot=$here/entry.zig --dep contract -Mkernel_folded=kernel.zig -Mcontract=vera/lib/contract.zig"
$zig build-lib -dynamic -OReleaseFast -fstrip -mcpu=x86_64_v3 $modules --cache-dir cache -femit-bin=libhost.so
$zig build-obj -OReleaseFast -fstrip -target nvptx64-cuda-none -mcpu sm_80 $modules --cache-dir cache -fno-emit-bin -femit-asm=bsim4.ptx
wc -c bsim4.ptx libhost.so; grep -c "" bsim4.ptx; for w in "fma.rn.f64" "add.f64" "sub.f64" "mul.f64" "div" "sqrt" "call" "selp" "setp" "bra" "ld.global" "st.global" "ld.param" ".local"; do echo "$w $(grep -c -- "$w" bsim4.ptx || true)"; done
