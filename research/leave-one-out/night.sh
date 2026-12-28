#!/bin/bash
# night.sh   the timed run of leave.py, detached and by itself: setsid nohup bash night.sh > /dev/null 2>&1 &
# It waits for the end of the lead's own night run (its log says "end"; past 04:30 of the 29th it goes on without), then for both groups of four cores and the whole machine's lock,
# so that no job of ours begins beside it; what still runs is moved off cores 0 to 7 and given ten minutes to end. Nobody else's process is touched. It ends by 08:00.
C=$(cd "$(dirname "$0")" && pwd); W=/home/omare/Documents/Projects/Ongoing/spice-work/claude/work; d=$W/build; n=$W/leave-one-out; log=$n/night.log; before=$W/final/night-alone/log
mkdir -p "$n"; echo "ready $(date "+%d %T"), pid $$" >> "$log"
until grep -q '^end .*Dec 29' "$before" 2>/dev/null || [ "$(date +%d%H%M)" -ge "${1:-290430}" ]; do sleep 20; done
. "$d/cores.sh"; exec 7> "$d/group0.lock" 6> "$d/group1.lock" 8> "$d/whole.lock"; flock 7; flock 6; flock 8; touch "$d/used/0" "$d/used/1"
trap 'rm -f "$d/used/0" "$d/used/1"; repin 6>&- 7>&- 8>&-; echo "ENDED $(date "+%d %T")" >> "$log"' EXIT; repin 6>&- 7>&- 8>&-
for _ in $(seq 20); do [ -z "$(ls "$d/busy")" ] && break; sleep 30; done
echo "begin all $(date "+%d %T"), busy jobs of ours left: $(ls "$d/busy" | wc -l)" >> "$log"
cd "$n" && taskset -c 8 python3 -B "$C/leave.py" run 0750 >> "$log" 2>&1 6>&- 7>&- 8>&-; echo "end all, exit $? $(date "+%d %T")" >> "$log"
