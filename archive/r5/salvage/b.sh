#!/bin/sh
# Builds the pruned ESpice copy; always under the shared lock.
cd /home/claude/work/r5/salvage/es
exec flock /home/claude/work/build/heavy.lock timeout ${T:-590} python3 -m ziglang build -j1 -Dgpu=false -Dcuda-arch=none -Dhip-arch=none --cache-dir /home/claude/work/r5/salvage/zc --prefix /home/claude/work/r5/salvage/out "$@"
