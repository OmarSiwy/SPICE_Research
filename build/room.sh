#!/bin/bash
# room.sh [<GB>]: keep that much disk free (12). Removes whole .zig-cache folders of our own worktrees, the largest first,
# never one that a zig process works in or that a build touched in the last 15 minutes. Whole folders only: Zig's cache
# breaks when part of it is missing. Everything in them is made again by the next build.
want=${1:-12}
free() { df --output=avail -BG /home/claude/work | tail -1 | tr -dc 0-9; }
[ "$(free)" -lt "$want" ] || exit 0
exec 7>/home/claude/work/build/room.lock; flock -n 7 || exit 0
busy=$(for p in $(pgrep -f 'ziglang|/zig |/maker |/build '); do readlink "/proc/$p/cwd"; done | sort -u)
du -sm /home/claude/work/*/.zig-cache /home/claude/work/*/research/*/.zig-cache 2>/dev/null | sort -rn | while read -r mb dir; do
  [ "$(free)" -lt "$want" ] || break
  tree=${dir%/.zig-cache}; root=/home/claude/work/$(cut -d/ -f5 <<< "$dir")
  grep -q "^$root\(/\|\$\)" <<< "$busy" && continue
  [ -z "$(find "$dir" -maxdepth 2 -mmin -15 -print -quit)" ] || continue
  rm -rf "$dir"; echo "room.sh: removed $dir ($mb MB)" | tee -a /home/claude/work/build/room.log >&2
done
[ "$(free)" -ge "$want" ] || echo "room.sh: only $(free) GB free: remove your own old outputs" >&2
