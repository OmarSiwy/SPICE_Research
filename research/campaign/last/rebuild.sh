#!/bin/bash
# ES-BUILD: what `zig build test` does when nothing changed, and from another folder on the same caches. Seconds, and the
# summary's count of steps that ran again.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../../.." && pwd); Z="python3 -m ziglang"; C=/tmp/shared-cache
one() { local t=$SECONDS; (cd "$1" && $Z build test --cache-dir $C --summary all 2>&1 | grep -v "^ *$" > /tmp/out.txt) || true
  echo "$2: $((SECONDS - t)) s; $(grep -m1 'Build Summary' /tmp/out.txt); cached $(grep -c ' cached' /tmp/out.txt), run again $(grep -cE ' success' /tmp/out.txt)"; grep -E ' success' /tmp/out.txt | sort | uniq -c | sort -rn > /tmp/ran.txt || true; head -${3:-0} /tmp/ran.txt; }
one "$root" first; one "$root" "unchanged" 12; one "$root" "unchanged, once more" 0
rm -rf /tmp/other && mkdir /tmp/other && git -C "$root" archive HEAD | tar x -C /tmp/other; one /tmp/other "from another folder" 12
