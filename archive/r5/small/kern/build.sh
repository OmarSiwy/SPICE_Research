#!/bin/sh
set -e
cd /home/claude/work/r5/small/kern
python3 -m ziglang build-lib -dynamic -OReleaseFast -fstrip -j1 -lc \
  --dep contract --dep vera_abi --dep generated -Mroot=lib.zig \
  -Mcontract=/home/claude/work/vera-fork/lib/contract.zig \
  -Mvera_abi=/home/claude/work/cc-vera/src/vera/abi.zig \
  --dep contract -Mgenerated=/home/claude/work/vera-gen/bsim4va.zig \
  --cache-dir /home/claude/work/r5/small/zc \
  -femit-bin=libb4.so
