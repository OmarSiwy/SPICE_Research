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
  # Ours that were started past the queue: a process that works in our folders and may run on every core, or on what an earlier call
  # left it. A timed run is bound to its cores and stays; nothing of the desktop works in these folders, and claude and shells stay.
  python3 -I - "$list" <<'EOF'
import os, sys
spread = lambda text: {n for part in text.split(",") for n in range(int(part.split("-")[0]), int(part.split("-")[-1]) + 1)}
free, whole = spread(sys.argv[1]), set(range(32))
groups = [set(range(k, k + 4)) | set(range(k + 16, k + 20)) for k in (0, 4)]
for p in filter(str.isdigit, os.listdir("/proc")):
    try:
        name = open(f"/proc/{p}/comm").read()
        if "claude" in name or name in ("bash\n", "zsh\n", "node\n"): continue
        if not any(word in os.readlink(f"/proc/{p}/cwd") + "/" for word in ("/spice-work/", "/SPICE_Research/", "/dev/shm/")): continue
        if os.sched_getaffinity(int(p)) not in (whole, whole - groups[0], whole - groups[1], whole - groups[0] - groups[1]): continue
        for thread in os.listdir(f"/proc/{p}/task"): os.sched_setaffinity(int(thread), free)
    except OSError: pass
EOF
}
