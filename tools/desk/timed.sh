#!/bin/bash
# timed.sh <command>      a timed run of at most 4 workers: takes a free group of 4 real cores with an L3 of their own, 0-3 or
#                         4-7, runs the command there and names them in $CPUS (research/audit/ab.py and hw.py read it: do not
#                         pass cpus= yourself). Builds are moved off it and go on beside it, so compare in pairs, never against an old number.
# timed.sh all <command>  the whole machine, for more than 4 workers: stops every busy.sh job while it runs. Under 5 minutes.
#                         Every halt is a line "<start> <end>" of `halts`: the clock of a stopped job went on, so no time it took counts.
# Ends with ALONE, or DISTURBED (over 60% of one core of others' work on its cores: void, repeat it).
d=$(cd "$(dirname "$0")" && pwd); . "$d/cores.sh"
if [ "$1" = all ]; then
  shift; exec 7> "$d/group0.lock" 6> "$d/group1.lock" 8> "$d/whole.lock"; flock 7; flock 6; flock 8; cpus=0-15; set_=$(seq 0 31)
  stopped=$(ls "$d/busy"); halt=$(date +%s); trap 'for s in $stopped; do pkill -CONT -s "$s"; done; kill $keeper 2>/dev/null; wait $keeper 2>/dev/null; kill -CONT $(cat "$late") 2>/dev/null; rm -f "$late"; echo "$halt $(date +%s)" >> "$d/halts"' EXIT
  for s in $stopped; do pkill -STOP -s "$s"; done
  # And ours that were started past the queue, but for what belongs to this run.
  late=$(mktemp); me=$(ps -o sid= -p $$ | tr -d ' ')
  halt_strays() { found=$(python3 -I "$d/strays.py" $stopped "$me"); [ -z "$found" ] || { echo $found >> "$late"; kill -STOP $found 2>/dev/null; }; }
  # Again twice a second, for an agent may start one while the clock goes; on a core that no timed run is pinned to.
  halt_strays; (taskset -cp 15 $BASHPID > /dev/null; while sleep 0.5; do halt_strays; done) 6>&- 7>&- 8>&- & keeper=$!; sleep 0.3
else
  while :; do
    exec 7> "$d/group1.lock"; flock -n 7 && { group=1; cpus=4-7; set_="4 5 6 7 20 21 22 23"; break; }
    exec 7> "$d/group0.lock"; flock -w 5 7 && { group=0; cpus=0-3; set_="0 1 2 3 16 17 18 19"; break; }
  done
  touch "$d/used/$group"; trap 'rm -f "$d/used/$group"; repin' EXIT; repin
fi
export CPUS=$cpus
work() { awk -v want=" $(echo $set_) " '/^cpu[0-9]/{if (index(want, " " substr($1, 4) " ")) s += $2 + $3 + $4 + $7 + $8} END {print s}' /proc/stat; }
own() { awk '{print $16 + $17}' /proc/$$/stat; }
a=$(work); t=$(date +%s%N); o=$(own)
python3 -I "$d/who.py" $cpus "$(ps -o sid= -p $$ | tr -d ' ')" > "/tmp/who.$$" 6>&- 7>&- 8>&- & who=$!
taskset -c $cpus "$@" 6>&- 7>&- 8>&-; code=$?
kill $who; wait $who 2>/dev/null
others=$(( $(work) - a - ($(own) - o) )); took=$(( ($(date +%s%N) - t) / 10000000 )); share=$(( took > 0 ? 100 * others / took : 0 ))
[ $share -lt 60 ] && echo "ALONE on $cpus (others: $share% of a core)" || echo "DISTURBED on $cpus (others: $share% of a core): void; $(cat "/tmp/who.$$")"
rm -f "/tmp/who.$$"
exit $code
