#!/bin/bash
# busy.sh <command>: anything over 5 seconds whose result is no time: a build, a test, a count. Uses every core but the groups
# of 4 that a timed run holds at the moment (it is moved off them, and back). Start as many as you need: Zig's cache is
# shared and safe to use at once (NICE=0 is the merges' alone); no command sees the graphics card unless CUDA_VISIBLE_DEVICES=0 stands before it; two builds of one thing become one. `timed.sh all` stops it for a while.
d=$(cd "$(dirname "$0")" && pwd); . "$d/cores.sh"
mkdir -p "$d/slots" "$d/busy" "$d/used"
# At most 5 at once beside the merge (NICE=0): ten cold builds took 54 GB and swapped 30 on 24 December. The wrapper alone holds
# the slot, so it is free when the command ends. A busy.sh inside a busy.sh takes none.
if [ "${NICE:-10}" != 0 ] && [ -z "${BUSY_SLOT-}" ]; then
  while :; do for BUSY_SLOT in 1 2 3 4 5; do exec 9> "$d/slots/$BUSY_SLOT"; flock -n 9 && break 2; done; sleep 1; done; export BUSY_SLOT
fi
flock -s "$d/whole.lock" true
exec setsid -w bash -c 'd=$1; cores=$2; shift 2; echo "$*" > "$d/busy/$$"; trap "rm -f \"$d/busy/$$\"" EXIT; taskset -c $cores nice -n ${NICE:-10} env CUDA_VISIBLE_DEVICES="${CUDA_VISIBLE_DEVICES-}" "$@" 9>&-' busy "$d" "$(free_cores)" "$@"
