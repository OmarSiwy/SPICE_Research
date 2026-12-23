#!/bin/sh
# Builds the audit's drivers; each compile under the shared lock.
cd /home/claude/work/cc-audit/research/vs-ngspice
A=/home/claude/work/r5/audit-linear
b() { flock /home/claude/work/build/heavy.lock python3 -m ziglang build --cache-dir ../../.zig-cache -j1 "$@"; }
date
b -Drelease -Dprobe=true --prefix $A/bin/native-probe && date
b -Drelease -Dprobe=true -Dcpu=x86_64_v3 --prefix $A/bin/v3-probe && date
b -Drelease --prefix $A/bin/native && date
