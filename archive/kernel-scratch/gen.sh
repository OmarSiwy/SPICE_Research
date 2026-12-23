#!/bin/bash
# gen.sh <shape name> <file> <module>
cd /home/claude/work/kernel-scratch
./vera --expect-module=$3 --emit-zig --kernel $1.shape --allow=W0650 --allow=W0651 --allow=W0850 --color=never --display=drop -I ../cc-vera/models -o k_$1.zig ../cc-vera/models/$2.va 2>&1 | head -${4:-30}
ls -la k_$1.zig
