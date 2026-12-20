#!/bin/bash
# One card's session on a Modal GPU function: the programs on the volume
# in; the bitwise oracle (ReleaseFast, then Debug), then the calibration,
# with `oracle=passed` only when every oracle test of the ReleaseFast
# program passed on this card in this session (DECISIONS G6: the Debug
# program is reported beside it); results on the volume out, one directory
# per run. Each program runs pinned to the session's CPUs (`taskset`) and
# under a time limit, so a hang cannot spend the session. Args: BIN_TAG
# RUN_TAG COMMIT [calibrate|skip] [MODES, default "fast debug"]
set -u
BIN=/vol/bin-$1; OUT=/vol/out/$2; COMMIT=$3; CALIBRATE=${4:-calibrate}; MODES=${5:-fast debug}
mkdir -p "$OUT"
exec >"$OUT/session.log" 2>&1
echo "=== start $(date -u +%FT%TZ)"
nproc; grep -c '^processor' /proc/cpuinfo; grep -E -m4 'vendor_id|cpu family|^model\s|model name' /proc/cpuinfo
grep -E 'Cpus_allowed' /proc/self/status
python3 -c 'import os; print("affinity", len(os.sched_getaffinity(0)), "cpu_count", os.cpu_count())'
nvidia-smi --query-gpu=name,driver_version,memory.total,clocks.max.sm,clocks.max.mem --format=csv | tee "$OUT/smi.csv"
DRIVER=$(nvidia-smi --query-gpu=driver_version --format=csv,noheader | head -1 | tr -d ' ')
cp "$BIN"/gpu-oracle-* "$BIN"/circuit-core-calibrate /tmp/
PIN="taskset -c 0-$(( $(nproc) - 1 ))"
command -v taskset >/dev/null || PIN=""
echo "pin: ${PIN:-none}"
PASSED=0
for MODE in $MODES; do
    T0=$(date +%s%N)
    timeout -k 5 90 $PIN /tmp/gpu-oracle-$MODE >"$OUT/oracle-$MODE.txt" 2>&1
    RC=$?
    OK=$(grep -c '\.\.\.OK$' "$OUT/oracle-$MODE.txt")
    echo "oracle $MODE rc=$RC ok=$OK of 32 milliseconds=$(( ($(date +%s%N) - T0) / 1000000 ))"
    [ "$MODE" = fast ] && [ $RC -eq 0 ] && [ "$OK" -eq 32 ] && PASSED=1
done
[ "$CALIBRATE" = calibrate ] || { echo "=== end $(date -u +%FT%TZ) (no calibration)"; exit 0; }
FLAG=""
[ $PASSED -eq 1 ] && FLAG="oracle=passed"
T0=$(date +%s%N)
timeout -k 5 240 $PIN /tmp/circuit-core-calibrate driver="$DRIVER" commit="$COMMIT" out="$OUT/machine.zon" $FLAG >"$OUT/calibrate.txt" 2>&1
echo "calibrate rc=$? milliseconds=$(( ($(date +%s%N) - T0) / 1000000 )) flag=$FLAG"
echo "=== end $(date -u +%FT%TZ)"
