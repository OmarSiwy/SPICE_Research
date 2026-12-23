#!/bin/bash
S=/home/claude/work/window-scratch; C=/home/claude/work/cc-window/.zig-cache; : > $S/step2.log
cd /home/claude/work/cc-window
python3 -m ziglang build check -j1 > $S/check2.log 2>&1; e=$?; echo "check $e" >> $S/step2.log; [ $e = 0 ] || { echo done >> $S/step2.log; exit 1; }
(cd research/vs-ngspice && python3 -m ziglang build --cache-dir $C -j1 -Doptimize=ReleaseFast --prefix $S/win-driver) > $S/win-driver.log 2>&1; echo "driver $?" >> $S/step2.log
timeout 1200 python3 -m ziglang build test -j1 -Dtest-filter=window -Dtest-filter=crossing -Dtest-filter=Flag -Dtest-filter=Pool -Dtest-filter=helpers -Dtest-filter=span > $S/test2.log 2>&1; echo "test $?" >> $S/step2.log
echo done >> $S/step2.log
