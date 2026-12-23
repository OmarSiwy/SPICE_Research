#!/bin/bash
S=/home/claude/work/window-scratch; cd $S/exp-src/research/vs-ngspice
python3 -m ziglang build --cache-dir ../../.zig-cache -j1 -Doptimize=ReleaseFast --prefix $S/exp-driver > $S/exp-driver.log 2>&1; echo "driver exp $?"; grep error: $S/exp-driver.log | head -5
