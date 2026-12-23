#!/bin/bash
# merge.sh <branch> "<message>"   the lead's one way into main: merges, refuses markers, stray files and headings that a merge
#                                 doubled, runs the gate (in ReleaseFast the roots with kernels; GitHub runs them all), then pushes. Stops at the first failure, the merge standing.
# merge.sh gate                   the checks, the gate and the push alone, on main as it is
set -euo pipefail
d=$(cd "$(dirname "$0")" && pwd); cd /home/omare/Documents/Projects/Ongoing/SPICE_Research
export PATH=/home/omare/Documents/Projects/Ongoing/spice-work/venv/bin:$PATH ZIG_LOCAL_CACHE_DIR=$PWD/.zig-cache
[ "$(git branch --show-current)" = main ] && [ -z "$(git status --porcelain)" ] || { echo "main is not clean"; exit 1; }
[ "$1" = gate ] || { git log --no-merges --format='  %h %s' main.."$1" | cut -c1-140; git merge -q --no-ff "$1" -m "$2"; git diff --shortstat HEAD~1 -- src | sed 's/^/src:/'; }
! git grep -nE '^(<<<<<<<|>>>>>>>)( |$)' -- . || { echo "conflict markers"; exit 2; }
doubled=$(for f in $(git diff --name-only origin/main -- 'docs/*.md' '*.md'); do [ ! -e "$f" ] || { grep '^## ' "$f" || true; } | sort | uniq -d | sed "s|^|$f: |"; done)
[ -z "$doubled" ] || { echo "headings twice:"; echo "$doubled"; exit 3; }
for step in "test" "test -Dprobe" "test-suites test-solver test-kernel test-assembly test-device -Doptimize=ReleaseFast" bench hotpath; do
  s=$(date +%s); "$d/busy.sh" python3 -m ziglang build $step > /tmp/gate.log 2>&1 || { tail -60 /tmp/gate.log; echo "FAILED: $step"; exit 4; }
  echo "ok $step $(($(date +%s) - s)) s"
done
python3 tools/check_style.py src tests bench tools build build.zig
git push -q github main && git fetch -q origin && echo "pushed $(git log --oneline -1)"
