#!/bin/bash
# The core's exact factor for the machine this runs on, into <data>/build/libexact.so (on a runner; at home: build/program.sh).
set -e
cd "$(dirname "$0")"
python3 -m ziglang build -Doptimize=ReleaseFast
mkdir -p "${TESTBED_DATA:-/home/claude/work/testbed-data}/build"
cp zig-out/lib/libexact.so "${TESTBED_DATA:-/home/claude/work/testbed-data}/build/"
