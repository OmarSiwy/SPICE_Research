#!/bin/sh
# zb.sh ROOT.zig OUT [ZIG FLAGS...]: ReleaseFast build under the shared lock. GEN overrides the generated device.
root=$1; out=$2; shift; shift
gen=${GEN:-/home/claude/work/vera-gen/bsim4va.zig}
flock /home/claude/work/build/heavy.lock python3 -m ziglang build-exe -OReleaseFast -j1 "$@" --dep contract --dep generated -Mroot=$root -Mcontract=/home/claude/work/vera-fork/lib/contract.zig --dep contract -Mgenerated=$gen -femit-bin=$out 2>&1 | head -40
