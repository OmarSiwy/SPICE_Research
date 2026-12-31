#!/bin/sh
# Builds the testbed's transistor into $TESTBED_DATA/model/libmodel.so from the files public.sh generated (a minute, by
# build/build.sh). They were copied once into $TESTBED_DATA/model, so that a later change elsewhere cannot move a verdict:
#   bsim4va.zig, kernel_folded.zig, kernel_flags.zig   checked against generated.sha256, which a runner's agree with
#   contract/              VerA's host library at the same commit, lib/ of Scouren/VerA 591672b0
#   abi.zig, vera/         the core's card code, from src/device/vera
set -e
here=$(cd "$(dirname "$0")" && pwd)
data=${TESTBED_DATA:-/home/claude/work/testbed-data}/model
cp "$here/lib.zig" "$data/lib.zig"
cd "$data"
sha256sum -c "$here/generated.sha256"
python3 "$here/two.py"
python3 -m ziglang build-lib -dynamic -OReleaseFast -fstrip -j1 -lc \
  --dep contract --dep vera_abi --dep generated --dep kernel_folded --dep kernel_flags --dep kernel_two -Mroot=lib.zig \
  -Mcontract=contract/contract.zig -Mvera_abi=abi.zig --dep contract -Mgenerated=bsim4va.zig \
  --dep contract -Mkernel_folded=kernel_folded.zig --dep contract -Mkernel_flags=kernel_flags.zig \
  --dep contract -Mkernel_two=kernel_two.zig \
  --cache-dir cache -femit-bin=libmodel.so
ln -sf libmodel.so libroot.so   # the soname Zig gives it: the root module
sha256sum libmodel.so
