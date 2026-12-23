#!/bin/bash
cd /home/claude/work/window-scratch/tip; cat /proc/loadavg; git log --oneline -1; git status --short | head -3; timeout 1700 python3 -m ziglang build hotpath -j1; echo "exit $?"; cat /proc/loadavg
