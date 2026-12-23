#!/bin/bash
cd /home/claude/work/circuit-core && python3 -m ziglang build -j1 hotpath > /tmp/hot-main.log 2>&1; echo "exit $? $(git rev-parse --short HEAD) $(date)" >> /tmp/hot-main.log
