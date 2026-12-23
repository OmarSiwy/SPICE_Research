#!/bin/bash
cd /home/claude/work/cc-window; timeout 900 python3 -m ziglang build test -j1 -Dtest-filter="the latest order" > /home/claude/work/window-scratch/late.log 2>&1 & p=$!
for i in $(seq 90); do sleep 10; kill -0 $p 2>/dev/null || break; t=$(pgrep -f "suites_probe_off --cache" | head -1); [ -n "$t" ] && { n=$((n+1)); [ $n = 4 ] && { gdb -p $t -batch -ex "thread apply all bt 8" > /home/claude/work/window-scratch/late.bt 2>&1; kill $p; pkill -P $p; kill $t; break; }; }; done; wait $p; echo "exit $?"
