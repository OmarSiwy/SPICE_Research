#!/bin/bash
# shape.sh <name> <model> <reference> <units> <cards zon text file>: writes <name>.shape
set -e
cd /home/claude/work/kernel-scratch; mkdir -p shape_$1; cp ../cc-vera/bench/cards/*.zon ../cc-vera/models/cards/*.zon shape_$1/ 
printf 'pub const units = %s;\npub const reference = "%s";\npub const cards = .{\n%s\n};\n' "$4" "$3" "$5" > shape_$1/shape.zig
flock /home/claude/work/build/heavy.lock python3 -m ziglang build-exe -ODebug --dep contract --dep vera_abi --dep shape --dep generated -Mroot=../cc-vera/src/vera/shape.zig -Mcontract=../vera-fork/lib/contract.zig -Mvera_abi=../cc-vera/src/vera/abi.zig -Mshape=shape_$1/shape.zig --dep contract -Mgenerated=$2.zig --name dump_$1 --cache-dir cache
./dump_$1 > $1.shape; wc -l $1.shape
