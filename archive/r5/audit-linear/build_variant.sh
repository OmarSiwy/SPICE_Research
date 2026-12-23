#!/bin/sh
# Builds hotpath-variants for each named variant into bin/var-<name>.
A=/home/claude/work/r5/audit-linear
cd /home/claude/work/cc-audit/research/hotpath/linear
for v in "$@"; do
flock /home/claude/work/build/heavy.lock sh -c "python3 variants.py $v && python3 -m ziglang build --cache-dir ../../../.zig-cache -j1 -Dvariants --prefix $A/bin/var-$v" 2>&1 | grep -v "failed command" | head -30
ls -la $A/bin/var-$v/bin
done
