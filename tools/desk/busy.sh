#!/bin/bash
# busy.sh <command>: anything over 5 seconds whose result is no time: a build, a test, a count. Uses every core but the groups
# of 4 that a timed run holds at the moment (it is moved off them, and back). Start as many as you need: Zig's cache is
# shared and safe to use at once (NICE=0 is the merges' alone); no command sees the graphics card unless CUDA_VISIBLE_DEVICES=0 stands before it; two builds of one thing become one. `timed.sh all` stops it for as long as that run takes.
d=$(cd "$(dirname "$0")" && pwd); . "$d/cores.sh"
mkdir -p "$d/slots" "$d/busy" "$d/used"
# Two lanes beside the merge (NICE=0): four short jobs, and seven long ones, so that a test of seconds never waits for a build of
# minutes. A long one also waits for 12 GB of free memory: ten cold builds took 54 GB and swapped 30 on 24 December. The wrapper
# alone holds the slot, so it is free when the command ends. A busy.sh inside a busy.sh takes none.
if [ "${NICE:-10}" != 0 ] && [ -z "${BUSY_SLOT-}" ]; then
  # Short is a build that is none of the long ones; a script is long, whatever it does: four of them had held the short lane on 25 December.
  long=; case "$* " in *Dmodels=all*|*ReleaseFast*|*" programs "*|*"build test "*) long=1;; *" build "*) ;; *) long=1;; esac
  case "$*" in *Dtest-filter=*) case "$*" in *Dmodels=all*|*ReleaseFast*) ;; *) long=;; esac;; esac
  while :; do
    for BUSY_SLOT in $([ -n "$long" ] && echo 5 6 7 8 9 10 11 || echo 1 2 3 4); do exec 9> "$d/slots/$BUSY_SLOT"; flock -n 9 && break 2; done; sleep 1
  done; export BUSY_SLOT
  [ -z "$long" ] || for _ in $(seq 300); do [ "$(awk '/^MemAvailable/ {print int($2 / 1048576)}' /proc/meminfo)" -lt 12 ] || break; sleep 2; done
fi
# A model compiles in a process of 1 to 1.5 GB, and a build starts as many as there are processors: three at once took 61 GB on 25 December.
if [ "${NICE:-10}" != 0 ] && [ "${2-} ${3-} ${4-}" = "-m ziglang build" ]; then case "$*" in *" -j"*) ;; *) set -- "$1" -m ziglang build -j6 "${@:5}" ;; esac; fi
# Every worktree of this project builds at one path, or each compiles every model for itself (tree.sh).
case " $* " in *" -m ziglang build "*|*"python-zig build "*) [ ! -e build/shapes.zig ] || set -- "$d/tree.sh" "$@" ;; esac
# The job asks once more behind its name in `busy`: a halt that began between the two has not seen it.
flock -s "$d/whole.lock" true
# What a job leaves behind ends with it: fifteen ngspice of a judge that had been killed held half the machine for an hour on 26 December.
exec setsid -w bash -c 'ulimit -c 0; d=$1; cores=$2; shift 2; echo "$*" > "$d/busy/$$"; flock -s "$d/whole.lock" true; trap "rm -f \"$d/busy/$$\"; for left in \$(pgrep -s $$); do [ \$left = $$ ] || kill -9 \$left 2>/dev/null; done" EXIT; taskset -c $cores nice -n ${NICE:-10} env CUDA_VISIBLE_DEVICES="${CUDA_VISIBLE_DEVICES-}" "$@" 9>&-' busy "$d" "$(free_cores)" "$@"
