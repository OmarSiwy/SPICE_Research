#!/bin/bash
# Round 7 a, on a runner, in research/testbed: run.sh forget|clocks|lanes <case>...
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); export TESTBED_DATA=${TESTBED_DATA:-/home/claude/work/testbed-data}; what=$1; shift
make -s -j4; T=$TESTBED_DATA/build/testbed
case " $* " in *_use*|*digital_pll*) bash ../campaign/combined/prepare.sh layouts in_use ;; esac
for c in "$@"; do case $c in *_use|digital_pll|caravel*) ;; *) python3 "$here/islands.py" "$c" ;; esac; done
case $what in
forget) for c in "$@"; do echo "== $c"; $T tran "$c" "data=$TESTBED_DATA" ideas=r7a-forget | grep -a FORGET; done ;;
clocks) for c in "$@"; do $T tran "$c" "data=$TESTBED_DATA" ideas=ce-publish "waveform=/tmp/$c.points" > /tmp/out.json; python3 "$here/clocks.py" "$c=/tmp/$c.points" "$c"; done ;;
lanes) for c in "$@"; do python3 "$here/lanes.py" "$c"; done ;;
esac
