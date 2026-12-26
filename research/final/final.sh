#!/bin/bash
# final.sh <headlines|all|night>   the final measurement (final.py), a row at a time under `timed.sh all`; the log is final.log, the numbers final.jsonl.
#   headlines   at most 130 minutes     all   some 45     night   ngspice's whole run of layout_rw, 3.6 hours by projection
# Before it, beside other work and once: `final.py careful` (the runs that judge both sides) and `final.py ask` (the circuits one side did not end in the old records).
# Only on the lead's call, with the machine given: single rows hold every other job for up to half an hour, where timed.sh wants five minutes.
# It does not begin beside a program that the halt will not take, and says a row void that does not end ALONE with exit 0; `final.sh <part> again` runs those once more.
C=$(cd "$(dirname "$0")" && pwd); W=${WORK:-/home/omare/Documents/Projects/Ongoing/spice-work/claude/work}; export FINAL_OUT=${FINAL_OUT:-$W/final}
mkdir -p "$FINAL_OUT"; l=$FINAL_OUT/final.log; cd "$FINAL_OUT" || exit 1; part=$1; again=$2
echo "=== $(date) $part $again" >> $l; trap 'echo "FINAL ${part} ENDED $(date +%T)" | tee -a $l' EXIT
python3 $C/final.py files | tee -a $l; [ "${PIPESTATUS[0]}" = 0 ] || exit 1
python3 -I $C/theirs.py | tee -a $l
[ "${PIPESTATUS[0]}" = 0 ] || [ -n "$ANYWAY" ] || { echo "NOT BEGUN: a program that the halt will not take is at work" | tee -a $l; exit 1; }
row() {  # <name in final.jsonl> <words of final.py run>
  name=$1; shift
  if [ -n "$again" ]; then grep "\"row\": \"$name\", \"verdict\"" final.jsonl | tail -1 | grep -q "exit 0 ALONE" && return 0; fi
  $W/build/timed.sh all python3 $C/final.py run "$@" > row.txt 2>&1; code=$?
  cat row.txt >> $l; python3 $C/final.py verdict "$name" "exit $code $(tail -1 row.txt)"; echo "== $name: exit $code $(date +%T) $(tail -1 row.txt | cut -c1-60)" | tee -a $l
}
case $part in
  headlines) for r in logic_10k drawn_10k drawn_10k_2ns logic_10k_awake asap7_4000 asap7_1000 pll_settled pll grid_1m ibmpg6 layout_rw; do row $r $r; done ;;
  all) for k in 0 1 2 3 4 5 6 7; do row "piece $k" all $k 8; done ;;
  night) row layout_rw_night layout_rw_night ;;
  *) sed -n 2,7p "$C/final.sh"; exit 1 ;;
esac
python3 $C/final.py table | tee -a $l
