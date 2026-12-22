#!/bin/sh
cd /home/claude/work/r5/audit-loops/driver-lab
flock /home/claude/work/build/heavy.lock python3 -m ziglang build --cache-dir /home/claude/work/cc-audit/.zig-cache -j1 --prefix /home/claude/work/r5/audit-loops/bin/lab > ../logs/build-lab.log 2>&1; echo exit $? >> ../logs/build-lab.log
