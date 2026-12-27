#!/bin/bash
# final.sh <row>... | all | table   the final measurement (final.py) on a machine that others use, a row at a time, the rows in the order given; the log is final.log, the numbers final.jsonl.
# It takes both groups of four cores that timed.sh keeps, 0 to 7: our own builds move to the others meanwhile, and nothing is halted. A row can be stopped and asked again, and counts by its last run.
# Before it, beside other work and once: the steps of before.py.
C=$(cd "$(dirname "$0")" && pwd); W=${WORK:-/home/omare/Documents/Projects/Ongoing/spice-work/claude/work}; export FINAL_OUT=${FINAL_OUT:-$W/final}
[ -n "$1" ] || { sed -n 2,5p "$C/final.sh"; exit 1; }
mkdir -p "$FINAL_OUT"; l=$FINAL_OUT/final.log; cd "$FINAL_OUT" || exit 1
[ "$1" != table ] || exec python3 -B "$C/final.py" table
python3 -B "$C/final.py" files | tee -a "$l"; [ "${PIPESTATUS[0]}" = 0 ] || exit 1
d=$W/build; . "$d/cores.sh"; exec 7> "$d/group0.lock" 6> "$d/group1.lock"; flock 7; flock 6; touch "$d/used/0" "$d/used/1"
trap 'rm -f "$d/used/0" "$d/used/1"; repin 6>&- 7>&-; echo "ENDED $(date "+%d %T")" | tee -a "$l"' EXIT; repin 6>&- 7>&-
echo "=== $(date) $*" >> "$l"
row() {  # <name in final.jsonl> <words of final.py run>
  name=$1; shift
  python3 -B "$C/final.py" run "$@" > row.txt 2>&1 6>&- 7>&-; code=$?
  cat row.txt >> "$l"; python3 -B "$C/final.py" verdict "$name" "exit $code"; echo "== $name: exit $code $(date +%T)" | tee -a "$l"
}
if [ "$1" = all ]; then for k in 0 1 2 3 4 5 6 7; do row "piece $k" all $k 8; done; else for r in "$@"; do row "$r" "$r"; done; fi
python3 -B "$C/final.py" table | tee -a "$l"
