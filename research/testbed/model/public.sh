#!/bin/bash
# Makes the testbed's transistor from public sources alone: VerA with its straight-line kernels at the commit named below,
# models/bsim4va.va, the card code of src/device/vera, and the two card shapes in shapes/ (numbers VerA's writeShape took from
# bench/cards; make_shapes.sh). Home and the runners use the same generated files, so they agree in the last digit.
#
#   public.sh <folder>       writes <folder>/{bsim4va,kernel_folded,kernel_flags}.zig, SHA256 and libmodel.so
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
mkdir -p "$1"
cd "$1"
zig="python3 -m ziglang"
# Not build.zig.zon's pin: a change of the core's compiler must not move a verdict of the campaign. The core's kernels since
# ee73946 (docs/DECISIONS.md VK10) differ from these in the memory they no longer keep. Move both lines, generated.sha256 and
# the files under $TESTBED_DATA/model together.
repository=Scouren/VerA
commit=591672b03cfb77f31784b8593c7c713315de44c0
[ -d vera-src ] || git clone -q "https://github.com/$repository" vera-src
git -C vera-src checkout -q "$commit"
(cd vera-src && $zig build -Doptimize=fast -Dcpu=x86_64_v3)
contract=$PWD/vera-src/lib/contract.zig
generate() { vera-src/zig-out/bin/vera --expect-module=bsim4va --emit-zig "${@:2}" --allow=W0650 --allow=W0651 --allow=W0850 --color=never --display=drop \
  --contract "$contract" -I "$root/models" -o "$1" "$root/models/bsim4va.va"; }
generate bsim4va.zig
generate kernel_folded.zig --kernel "$here/shapes/folded.shape"
generate kernel_flags.zig --kernel "$here/shapes/flags.shape"
sha256sum bsim4va.zig kernel_folded.zig kernel_flags.zig | tee SHA256
cmp SHA256 "$here/generated.sha256"
mkdir -p vera
cp "$root/src/device/vera/card.zig" "$root/src/device/vera/tables.zig" vera/
cp "$root/src/device/vera/abi.zig" "$here/lib.zig" .
python3 "$here/two.py"
$zig build-lib -dynamic -OReleaseFast -fstrip -j1 -lc -mcpu=x86_64_v3 \
  --dep contract --dep vera_abi --dep generated --dep kernel_folded --dep kernel_flags --dep kernel_two -Mroot=lib.zig \
  "-Mcontract=$contract" -Mvera_abi=abi.zig --dep contract -Mgenerated=bsim4va.zig \
  --dep contract -Mkernel_folded=kernel_folded.zig --dep contract -Mkernel_flags=kernel_flags.zig --dep contract -Mkernel_two=kernel_two.zig --cache-dir cache -femit-bin=libmodel.so
ln -sf libmodel.so libroot.so
