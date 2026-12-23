#!/bin/sh
# Builds the audit's own driver (research/hotpath/linear); $1 = native|v3.
cd /home/claude/work/cc-audit/research/hotpath/linear
A=/home/claude/work/r5/audit-linear
case $1 in v3) cpu=-Dcpu=x86_64_v3;; *) cpu=;; esac
flock /home/claude/work/build/heavy.lock python3 -m ziglang build --cache-dir ../../../.zig-cache -j1 $cpu --prefix $A/bin/hp-$1
