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
  # Ours that were started past the queue: a process that works in our folders and may run on every core or on what an earlier
  # call left it. A timed run is bound to four cores and stays; nothing of the desktop works in these folders, and claude stays.
  for p in $(pgrep -u "$(id -u)" -v -x '.*claude.*|node|zsh|bash'); do
    case "$(readlink "/proc/$p/cwd" 2>/dev/null)" in */spice-work/*|*/SPICE_Research*|/dev/shm/*) ;; *) continue;; esac
    case "$(awk '/^Cpus_allowed_list/ {print $2}' "/proc/$p/status" 2>/dev/null)" in 0-31|8-15,24-31|0-3,8-19,24-31|4-15,20-31) taskset -apc "$list" "$p" > /dev/null 2>&1;; esac
  done
}
