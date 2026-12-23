#!/bin/bash
# busy.sh <command>: anything over 5 seconds whose result is no time: a build, a test, a count. Uses every core but the groups
# of 4 that a timed run holds at the moment (it is moved off them, and back). Start as many as you need: Zig's cache is
# shared and safe to use at once; two builds of one thing become one. `timed.sh all` stops it for a while.
d=$(cd "$(dirname "$0")" && pwd); . "$d/cores.sh"
flock -s "$d/whole.lock" true
exec setsid -w bash -c 'd=$1; cores=$2; shift 2; echo "$*" > "$d/busy/$$"; trap "rm -f \"$d/busy/$$\"" EXIT; taskset -c $cores nice "$@"' busy "$d" "$(free_cores)" "$@"
