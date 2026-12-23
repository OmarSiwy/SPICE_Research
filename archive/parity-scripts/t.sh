#!/bin/bash
# Runs filtered tests under the shared lock; prints errors and the summary only.
cd /home/claude/work/cc-parity
args=()
for f in "$@"; do args+=("-Dtest-filter=$f"); done
flock /home/claude/work/build/heavy.lock python3 -m ziglang build test -j1 "${args[@]}" > /tmp/parity_t.log 2>&1
code=$?
grep -E 'error|failed|Summary|passed|FAIL|expected|found' /tmp/parity_t.log | grep -v '^failed command' | head -40
echo EXIT $code
