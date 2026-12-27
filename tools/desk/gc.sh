#!/bin/bash
# gc.sh [<budget in GB>]: empties the shared Zig cache once it is over its budget (125), with every build stopped. Zig 0.17.1 has no
# collector of its own, and a cache with holes fails a build that hits them, so all of it goes: a cold build is 90 s.
# Run by merge.sh after a push. New busy.sh jobs wait at the lock; running builds are waited for, 20 minutes at most.
set -u
# Copies of our programs that an interrupted timing left in memory (/dev/shm): pair.<pid> of a dead process, and ab.py's folders of
# <turn>-<program>, older than three hours and with no process in them. 15 GB of them had pushed the machine into swap on 24 December.
for f in /dev/shm/pair.*; do [ ! -e "$f" ] || [ -d "/proc/$(echo "${f##*/}" | cut -d. -f2)" ] || rm -f "$f"; done
for t in /dev/shm/tmp*/; do
  [ -e "${t}0-0" ] && [ -e "${t}0-1" ] && [ -n "$(find "$t" -maxdepth 0 -mmin +180)" ] && ! ls -l /proc/[0-9]*/exe /proc/[0-9]*/cwd 2>/dev/null | grep -qF "${t%/}/" && rm -rf "$t"
done
d=$(cd "$(dirname "$0")" && pwd); cache=/home/omare/Documents/Projects/Ongoing/SPICE_Research/.zig-cache; budget=${1:-125}
"$d/links.sh"; for own in "$cache" "$d"/../zig-own/*/; do [ ! -d "$own/o" ] || "$d/slim.sh" "$own" 90 || true; done; [ "$budget" != 1 ] || [ "$(df --block-size=1G --output=avail "$cache" | tail -1)" -lt 25 ] || { echo "the copies of programs were enough"; exit 0; }
size=$(du -s --block-size=1G "$cache" 2>/dev/null | cut -f1); free=$(df --block-size=1G --output=avail "$cache" | tail -1 | tr -d ' ')
[ "$size" -gt "$budget" ] || { echo "cache ${size} GB of $budget, $free GB free"; exit 0; }
exec 8> "$d/whole.lock"; flock 8
# Compilers and build runners at work in this cache; a shell that only waits to start one is none.
builds() { for p in $(pgrep -x 'zig|maker'); do tr '\0' '\n' < "/proc/$p/environ" 2>/dev/null | grep -qx "ZIG_LOCAL_CACHE_DIR=$cache" && echo "$p"; done; }
for _ in $(seq 240); do [ -n "$(builds)" ] || break; sleep 5; done
[ -z "$(builds)" ] || { echo "cache ${size} GB: builds still run after 20 minutes, not collected"; exit 0; }
trash=$cache/.collected.$$; mkdir -p "$trash"
for part in o h z tmp; do [ ! -e "$cache/$part" ] || mv "$cache/$part" "$trash/"; done
# The compiled models come back from seed.sh's copy, before a build may start.
seed=$d/../zig-seed; [ ! -d "$seed/o" ] || { cp -al "$seed/o" "$cache/"; for part in h z; do [ ! -e "$seed/$part" ] || cp -a "$seed/$part" "$cache/"; done; }
mkdir -p "$cache/tmp" "$cache/c" # without tmp/ zig ends with "configuration failed: FileNotFound"
flock -u 8; exec 8>&-
nice -n 19 rm -rf "$cache"/.collected.*
echo "collected ${size} GB; $(df --block-size=1G --output=avail "$cache" | tail -1 | tr -d ' ') GB free"
