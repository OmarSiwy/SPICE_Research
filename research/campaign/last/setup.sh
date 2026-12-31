#!/bin/bash
# The parts of the core's symbolic step, by size, on one thread. stamp.py puts time stamps into a copy of a
# commit's source. For a runner: only ratios within one job mean anything.
#   setup.sh build [<commit>]    the driver with stamps
#   setup.sh compile             the ordering alone (ordering.zig)
#   setup.sh parts <case>...     one line a case: ms of every part, of the second run of a process
#   setup.sh ordering            the pattern builder and the pivot sequence of a chain, 5,000 to 50,000 stages
#   setup.sh lanes               the bench's ensemble at 8,192 lanes (R4-LANESET)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../../.." && pwd); cd "$root"; Z="python3 -m ziglang"
case $1 in
build)      # build [<commit>]: this one, or another
  lscpu | grep -E 'Model name|L2|L3'; rm -rf /tmp/stamped && mkdir /tmp/stamped && git archive "${2:-HEAD}" | tar x -C /tmp/stamped
  python3 "$here/stamp.py" /tmp/stamped
  (cd /tmp/stamped/research/vs-ngspice && $Z build --cache-dir "$root/.zig-cache" -Drelease -Dprobe=true --prefix /tmp/stamped/out) 2>&1 | tail -20 ;;
compile)
  $Z build-exe -OReleaseFast --dep core --dep symbolic "-Mroot=$here/ordering.zig" -Mcore=src/base/core/root.zig --dep core -Msymbolic=src/solver/linear/sparse_lu/symbolic.zig -femit-bin=/tmp/ordering ;;
parts) shift; cd research/vs-ngspice; LABEL=${LABEL:-} python3 "$here/setup.py" /tmp/stamped/out/bin/vs-driver "$@" ;;
ordering) for r in 1 2; do taskset -c 0 /tmp/ordering; taskset -c 0 /tmp/ordering reduced; taskset -c 0 /tmp/ordering rail; done ;;
against)    # the driver of this commit against that of <commit>, run by run in turn on one core: ms of the whole run, and equal answers
  shift; old=$1; shift
  (cd research/vs-ngspice && $Z build --cache-dir ../../.zig-cache -Drelease --prefix /tmp/new) 2>&1 | tail -5
  rm -rf /tmp/old-source && mkdir /tmp/old-source && git archive "$old" | tar x -C /tmp/old-source
  (cd /tmp/old-source/research/vs-ngspice && $Z build --cache-dir "$root/.zig-cache" -Drelease --prefix /tmp/old) 2>&1 | tail -5
  cd research/vs-ngspice; python3 "$here/against.py" /tmp/old/bin/vs-driver /tmp/new/bin/vs-driver "$@" ;;
lanes)      # set-up of 8,192 lanes beside their run (R4-LANESET): the bench's own regions
  sed -i 's/samples = 1024/samples = 8192/' bench/ensemble_op.zig
  $Z build bench -Drelease -Dcase=ensemble_op 2>&1 | tail -40; git checkout -q bench ;;
esac
