#!/bin/bash
# own-cache.sh <name>   a Zig cache of one's own with every model compiled, by hard links from seed.sh's copy, in seconds; prints its path:
#                       export ZIG_LOCAL_CACHE_DIR=$(own-cache.sh trial-7). For many throw-away builds; `rm -rf` it when they are done.
set -eu
work=$(cd "$(dirname "$0")/.." && pwd); own=$work/zig-own/$1; rm -rf "$own"; mkdir -p "$own/tmp" "$own/c" # without tmp/ zig ends with "configuration failed: FileNotFound"
cp -al "$work/zig-seed/o" "$own/"; for part in h z; do [ ! -e "$work/zig-seed/$part" ] || cp -a "$work/zig-seed/$part" "$own/"; done
echo "$own"
