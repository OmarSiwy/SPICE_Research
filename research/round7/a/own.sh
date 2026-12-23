#!/bin/bash
# Round 7 a, B: on a runner, in research/testbed: own.sh <case>,... "<name=value ...>" ...
# ONCE=1: only the fine reference. Makes both references of a layout in use or of an own deck, then scores each setting against both.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); export TESTBED_DATA=${TESTBED_DATA:-/home/claude/work/testbed-data}; export MATRIX_DATA=$TESTBED_DATA
cases=$1; shift; D=$TESTBED_DATA/cases; twice=
make -s -j4
case ,$cases in *,v_*) python3 ../campaign/matrix/unseen2.py make | tail -3 ;; esac
case ,$cases, in *_use,*) bash ../campaign/combined/prepare.sh layouts in_use ;; esac
for c in ${cases//,/ }; do case $c in
  islands) [ -e "$D/$c.ngspice" ] || python3 "$here/islands.py" "$c" ;;
esac; done
for c in ${cases//,/ }; do case $c in *_use|islands)
  twice=$twice,$c
  [ -e "$D/$c.fine" ] || python3 -I ../campaign/matrix/stock.py "$c" --fine | cut -c1-120 &
  [ -n "${ONCE:-}" ] || [ -e "$D/$c.finer" ] || python3 -I ../campaign/matrix/stock.py "$c" --finer | cut -c1-120 &
esac; done; wait
JOBS=${JOBS:-2} python3 "$here/own_steps.py" "$cases" "$@"
[ -n "$twice" ] && [ -z "${ONCE:-}" ] || exit 0
for c in ${twice//,/ }; do python3 -I "$here/references.py" "$c"; done
second=$TESTBED_DATA-second; mkdir -p "$second/cases"
for f in "$TESTBED_DATA"/*; do [ "$(basename "$f")" = cases ] || ln -sfn "$f" "$second/"; done
for c in ${twice//,/ }; do for s in txt ngspice; do ln -sf "$D/$c.$s" "$second/cases/"; done; ln -sf "$D/$c.finer" "$second/cases/$c.fine"; done
echo "== against the finer reference"
JOBS=${JOBS:-2} TESTBED_DATA=$second python3 "$here/own_steps.py" "${twice#,}" "$@"
