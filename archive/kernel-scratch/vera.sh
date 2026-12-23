#!/bin/bash
# rebuild the Debug vera and copy it here
cd /home/claude/work/vera-fork
flock /home/claude/work/build/heavy.lock python3 -m ziglang build -j1 run -- --version > /tmp/kernel-vera-exe.log 2>&1 || { cut -c1-250 /tmp/kernel-vera-exe.log | grep -v "^failed command" | head -${1:-40}; exit 1; }
cp "$(ls -t .zig-cache/o/*/vera | head -1)" /home/claude/work/kernel-scratch/vera
