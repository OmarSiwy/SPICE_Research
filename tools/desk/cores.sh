# cores.sh (sourced): which processors builds may use: all but the groups of 4 cores that a timed run holds now (used/0, used/1).
free_cores() {
  local list=8-15,24-31
  [ -e "$d/used/0" ] || list=$list,0-3,16-19
  [ -e "$d/used/1" ] || list=$list,4-7,20-23
  echo "$list"
}
# Moves every running busy.sh job, with all its processes, onto them. Three passes: what a process not yet moved starts
# during one keeps the old cores, and so does all it starts later (make under make), until the next pass.
repin() {
  local list; list=$(free_cores)
  for _ in 1 2 3; do
    for s in $(ls "$d/busy"); do for p in $(pgrep -s "$s"); do taskset -apc "$list" "$p" > /dev/null 2>&1; done; done
    sleep 0.1
  done
  # And ours that were started past the queue, wherever they work (strays.py).
  python3 -I "$d/strays.py" repin "$list"
}
