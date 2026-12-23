#!/bin/bash
# nan.sh <shape> <model>
cd /home/claude/work/kernel-scratch
python3 -I nan.py $1 ${@:3}
python3 -m ziglang build-exe -ODebug --dep vera --dep vera_abi --dep shape --dep generated --dep kernel -Mroot=nan.zig --dep contract --dep vera_abi -Mvera=../cc-vera/src/vera/root.zig -Mvera_abi=../cc-vera/src/vera/abi.zig -Mshape=shape_$1/shape.zig --dep contract -Mgenerated=$2.zig --dep contract -Mkernel=t_$1.zig -Mcontract=../vera-fork/lib/contract.zig --name nan_$1 --cache-dir cache 2>&1 | head -40
./nan_$1 > nan_$1.log 2>&1
