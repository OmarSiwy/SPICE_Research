#!/bin/bash
# Builds the testbed's transistor from public sources alone, for a machine that has nothing of ours but this repository:
# VerA at the commit build.zig.zon pins, models/bsim4va.va, and the card code of src/vera. No straight-line kernels
# (they come from a compiler that is not published), so evaluations are VerA's own: the counts are the same.
#
#   public.sh <folder>       writes <folder>/libmodel.so; $VERA_ZIG names an already generated bsim4va.zig
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
mkdir -p "$1"
cd "$1"
zig="python3 -m ziglang"
pin=$(sed -n 's|.*git+https://github.com/\([^"]*/VerA#[0-9a-f]*\)".*|\1|p' "$root/build.zig.zon")   # owner/VerA#commit
commit=${pin#*#}
[ -n "$commit" ] || { echo "no VerA in build.zig.zon" >&2; exit 1; }
contract=${VERA_LIB:-$PWD/vera-src/lib}/contract.zig
if [ -n "${VERA_ZIG:-}" ]; then cp "$VERA_ZIG" bsim4va.zig; else
  [ -d vera-src ] || git clone -q "https://github.com/${pin%#*}" vera-src
  git -C vera-src checkout -q "$commit"
  (cd vera-src && $zig build -Doptimize=fast -Dcpu=x86_64_v3)
  vera-src/zig-out/bin/vera --expect-module=bsim4va --emit-zig --allow=W0650 --allow=W0651 --allow=W0850 --color=never --display=drop \
    --contract "$contract" -I "$root/models" -o bsim4va.zig "$root/models/bsim4va.va"
fi
mkdir -p vera
cp "$root/src/vera/card.zig" "$root/src/vera/tables.zig" vera/
cp "$root/src/vera/abi.zig" "$here/lib.zig" .
cp "$here/no_kernel.zig" kernel_folded.zig; cp "$here/no_kernel.zig" kernel_flags.zig   # Zig wants a file a module
$zig build-lib -dynamic -OReleaseFast -fstrip -j1 -lc -mcpu=x86_64_v3 \
  --dep contract --dep vera_abi --dep generated --dep kernel_folded --dep kernel_flags -Mroot=lib.zig \
  "-Mcontract=$contract" -Mvera_abi=abi.zig --dep contract -Mgenerated=bsim4va.zig \
  -Mkernel_folded=kernel_folded.zig -Mkernel_flags=kernel_flags.zig --cache-dir cache -femit-bin=libmodel.so
ln -sf libmodel.so libroot.so
