#!/bin/bash
# count.sh <command>: a run whose result is counts or a compile, not a time.
# At most two at a time on this machine (22 Dec, 14:15), one while a build runs; a waiting timed run goes first.
# Keep one under 10 minutes; what takes longer belongs on GitHub's machines (remote.sh).
d=/home/claude/work/build
hit=
# heavy.lock inside this would deadlock with timed.sh (22 Dec, 10:50): use build.sh.
for a in "$*" "$@"; do
  case $a in *heavy.lock*) hit=1;; esac
  # The testbed's run.py names the lock and takes it only for --timed.
  case " $* " in *run.py*--timed*) hit=1;; *run.py*) continue;; esac
  if [ -f "$a" ] && grep -qsI "heavy\.lock" "$a"; then hit=1; fi
done
[ -z "$hit" ] || { echo "count.sh: this command takes heavy.lock; use build.sh and take that lock out of it" >&2; exit 2; }
# Under build.sh the lock is ours already: waiting for it here would be waiting for ourselves.
case $(tr '\0' ' ' </proc/$PPID/cmdline) in *heavy.lock*) BUILD=1;; esac
if [ -z "${BUILD:-}" ]; then
  exec 9>$d/slot1.lock
  if ! flock -n 9; then
    exec 8>$d/slot2.lock; flock 8
    # The second slot takes its turn among the builds and the timed runs, then lets the next one go (polling starved, 22 Dec).
    flock $d/heavy.lock true
  fi
fi
flock -s $d/turn.lock true
exec flock -s $d/quiet.lock nice "$@"
