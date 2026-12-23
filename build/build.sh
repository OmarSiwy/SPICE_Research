#!/bin/bash
# build.sh <command>: a Zig build, or another heavy compile. One at a time,
# never beside a timed run. Locks are taken in one order everywhere: heavy,
# turn, quiet. Never put `flock heavy.lock` inside count.sh or timed.sh.
d=/home/claude/work/build
"$d/room.sh" 12
exec env BUILD=1 flock $d/heavy.lock $d/count.sh "$@"
