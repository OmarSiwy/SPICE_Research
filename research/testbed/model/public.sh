#!/bin/bash
# Makes the testbed's transistor from public sources alone: VerA with its straight-line kernels at the commit build.zig.zon pins,
# models/bsim4va.va, the card code of src/vera, and the two card shapes in shapes/ (numbers VerA's writeShape took from
# bench/cards; make_shapes.sh). Home and the runners use the same generated files, so they agree in the last digit.
#
#   public.sh <folder>       writes <folder>/{bsim4va,kernel_folded,kernel_flags}.zig, SHA256 and libmodel.so
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
mkdir -p "$1"
cd "$1"
zig="python3 -m ziglang"
pin=$(sed -n 's|.*git+https://github.com/\([^"]*/VerA#[0-9a-f]*\)".*|\1|p' "$root/build.zig.zon")   # owner/VerA#commit
commit=${pin#*#}
[ -n "$commit" ] || { echo "no VerA in build.zig.zon" >&2; exit 1; }
[ -d vera-src ] || git clone -q "https://github.com/${pin%#*}" vera-src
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
cp "$root/src/vera/card.zig" "$root/src/vera/tables.zig" vera/
cp "$root/src/vera/abi.zig" "$here/lib.zig" .
python3 "$here/two.py"
$zig build-lib -dynamic -OReleaseFast -fstrip -j1 -lc -mcpu=x86_64_v3 \
  --dep contract --dep vera_abi --dep generated --dep kernel_folded --dep kernel_flags --dep kernel_two -Mroot=lib.zig \
  "-Mcontract=$contract" -Mvera_abi=abi.zig --dep contract -Mgenerated=bsim4va.zig \
  --dep contract -Mkernel_folded=kernel_folded.zig --dep contract -Mkernel_flags=kernel_flags.zig --dep contract -Mkernel_two=kernel_two.zig --cache-dir cache -femit-bin=libmodel.so
ln -sf libmodel.so libroot.so
