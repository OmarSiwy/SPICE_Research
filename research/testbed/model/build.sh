#!/bin/sh
# Builds the testbed's transistor into $TESTBED_DATA/model/libmodel.so (about a minute, under the machine's lock).
# Inputs, copied once into $TESTBED_DATA/model so that a later change elsewhere cannot move a verdict:
#   bsim4va.zig            VerA's output for models/bsim4va.va           /home/claude/work/vera-gen
#   kernel_folded.zig, kernel_flags.zig   the straight-line kernels      /home/claude/work/kernel-scratch k_bench*.zig
#   contract/              VerA's host library                          /home/claude/work/vera-fork/lib
#   abi.zig, vera/         the core's card code, commit in vera/COMMIT   /home/claude/work/cc-vera/src/vera
set -e
here=$(cd "$(dirname "$0")" && pwd)
data=${TESTBED_DATA:-/home/claude/work/testbed-data}/model
cp "$here/lib.zig" "$data/lib.zig"
cd "$data"
flock /home/claude/work/build/heavy.lock python3 -m ziglang build-lib -dynamic -OReleaseFast -fstrip -j1 -lc \
  --dep contract --dep vera_abi --dep generated --dep kernel_folded --dep kernel_flags -Mroot=lib.zig \
  -Mcontract=contract/contract.zig -Mvera_abi=abi.zig --dep contract -Mgenerated=bsim4va.zig \
  --dep contract -Mkernel_folded=kernel_folded.zig --dep contract -Mkernel_flags=kernel_flags.zig \
  --cache-dir cache -femit-bin=libmodel.so
ln -sf libmodel.so libroot.so   # the soname Zig gives it: the root module
sha256sum libmodel.so
