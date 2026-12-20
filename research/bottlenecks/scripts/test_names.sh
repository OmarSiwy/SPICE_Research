#!/bin/sh
# Prints the name of every test of the named test binaries in the worktree's
# cache (the newest file of each name), one per line, prefixed with the
# binary's name. The default test runner prints "i/N name...OK" per test.
# Usage (from the worktree root): test_names.sh NAME...
for name in "$@"; do
  bin=$(ls -t .zig-cache/o/*/$name 2>/dev/null | head -1)
  if [ -z "$bin" ]; then echo "MISSING $name"; continue; fi
  $bin 2>&1 | perl -ne 'print "$1\n" if /^\d+\/\d+ (.*?)\.\.\./' | sed "s|^|$name\t|"
done
