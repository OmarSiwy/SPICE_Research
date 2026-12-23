#!/bin/bash
# drv.sh <name>: the development driver of the worktree into <name>-driver; run under build/build.sh
S=/home/claude/work/window-scratch; cd /home/claude/work/cc-window/research/vs-ngspice
python3 -m ziglang build --cache-dir ../../.zig-cache -j1 -Doptimize=ReleaseFast --prefix $S/$1-driver > $S/$1-driver.log 2>&1; echo "driver $1 $?"; grep error: $S/$1-driver.log | head -5
