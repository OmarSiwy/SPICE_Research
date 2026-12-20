#!/bin/bash
# One card's session on a Modal GPU function: the programs on the volume
# in; the bitwise oracle (ReleaseFast, then Debug), then the calibration,
# with `oracle=passed` only when every oracle test of both modes passed on
# this card in this session; results on the volume out, one directory per
# run. Args: BIN_TAG RUN_TAG COMMIT
set -u
BIN=/vol/bin-$1; OUT=/vol/out/$2; COMMIT=$3
mkdir -p "$OUT"
exec >"$OUT/session.log" 2>&1
echo "=== start $(date -u +%FT%TZ)"
nproc; free -g | head -2; grep -m1 'model name' /proc/cpuinfo
nvidia-smi --query-gpu=name,driver_version,memory.total,clocks.max.sm,clocks.max.mem --format=csv | tee "$OUT/smi.csv"
DRIVER=$(nvidia-smi --query-gpu=driver_version --format=csv,noheader | head -1 | tr -d ' ')
cp "$BIN"/gpu-oracle-* "$BIN"/circuit-core-calibrate /tmp/
PASSED=1
for MODE in fast debug; do
    T0=$(date +%s%N)
    /tmp/gpu-oracle-$MODE >"$OUT/oracle-$MODE.txt" 2>&1
    RC=$?
    echo "oracle $MODE rc=$RC milliseconds=$(( ($(date +%s%N) - T0) / 1000000 ))"
    OK=$(grep -c '\.\.\.OK$' "$OUT/oracle-$MODE.txt")
    echo "oracle $MODE ok=$OK of 32"
    [ $RC -eq 0 ] && [ "$OK" -eq 32 ] || PASSED=0
done
FLAG=""
[ $PASSED -eq 1 ] && FLAG="oracle=passed"
T0=$(date +%s%N)
/tmp/circuit-core-calibrate driver="$DRIVER" commit="$COMMIT" out="$OUT/machine.zon" $FLAG >"$OUT/calibrate.txt" 2>&1
echo "calibrate rc=$? milliseconds=$(( ($(date +%s%N) - T0) / 1000000 )) flag=$FLAG"
echo "=== end $(date -u +%FT%TZ)"
