#!/bin/bash
# merge.sh <branch> "<message>"   the lead's one way into main: merges, refuses markers, stray files and headings that a merge
#                                 doubled, runs the gate (in ReleaseFast the roots with kernels; GitHub runs them all), then pushes. Stops at the first failure, the merge standing.
# merge.sh gate                   the checks, the gate and the push alone, on main as it is
set -euo pipefail
d=$(cd "$(dirname "$0")" && pwd); cd /home/omare/Documents/Projects/Ongoing/SPICE_Research
export PATH=/home/omare/Documents/Projects/Ongoing/spice-work/venv/bin:$PATH ZIG_LOCAL_CACHE_DIR=$PWD/.zig-cache
# Another session's new notes in this folder stop nothing; a changed file, or a new one where the gate builds, does.
dirt() { git status --porcelain -uno; git status --porcelain -- src tests bench tools build build.zig build.zig.zon models research; }
[ "$(git branch --show-current)" = main ] && [ -z "$(dirt)" ] || { echo "main is not clean:"; dirt | sort -u | head; exit 1; }
[ "$1" = gate ] || { git log --no-merges --format='  %h %s' main.."$1" | cut -c1-140; git merge -q --no-ff "$1" -m "$2"; git diff --shortstat HEAD~1 -- src | sed 's/^/src:/'; }
! git grep -nE '^(<<<<<<<|>>>>>>>)( |$)' -- . || { echo "conflict markers"; exit 2; }
doubled=$(for f in $(git diff --name-only origin/main -- 'docs/*.md' '*.md'); do [ ! -e "$f" ] || { grep '^## ' "$f" || true; } | sort | uniq -d | sed "s|^|$f: |"; done)
[ -z "$doubled" ] || { echo "headings twice:"; echo "$doubled"; exit 3; }
python3 docs/research/check.py || { echo "the research record does not hold together"; exit 5; }
# A decision that is new since origin/main is found from the research record: some row or verdict names its code.
missing=$(git diff origin/main -- docs/DECISIONS.md | { grep -oP '^\+\*\*\K[A-Z]+[0-9]+(?=\.)' || true; } | sort -u | while read -r code; do
  git show origin/main:docs/DECISIONS.md | grep -q "^\*\*$code\." || grep -rqw "$code" docs/research --include='*.tsv' --include='*.md' --exclude-dir=sources || echo "$code"; done)
[ -z "$missing" ] || { echo "not in docs/research:" $missing; exit 6; }
steps=("test" "test -Dprobe" "test-suites test-solver test-kernel test-assembly test-device -Doptimize=ReleaseFast" bench hotpath)
# Tests, documents and research alone move no program.
! git diff --quiet origin/main -- src build build.zig build.zig.zon models tools bench || steps=("test")
for step in "${steps[@]}"; do
  s=$(date +%s); "$d/busy.sh" python3 -m ziglang build $step > /tmp/gate.log 2>&1 || { tail -60 /tmp/gate.log; echo "FAILED: $step"; exit 4; }
  echo "ok $step $(($(date +%s) - s)) s"
done
python3 tools/check_style.py src tests bench tools build build.zig
git push -q github main && git fetch -q origin && echo "pushed $(git log --oneline -1)"
"$d/gc.sh" || true
