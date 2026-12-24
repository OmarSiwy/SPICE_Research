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
# Every model, where what they are built of changed: the others build four of them.
git diff --quiet origin/main -- src/vera src/device/contract.zig models build/models.zig build/shapes.zig build.zig.zon || { steps+=("check -Dmodels=all")
  # The cards that leave things out and the noise of every model: the default build has four of them.
  [ ! -e tests/model_defaults.zig ] || steps+=("test-suites -Dmodels=all -Dtest-filter=model_defaults. -Dtest-filter=device_noise."); }
# The gate builds in a worktree of its own: nobody edits there, whatever happens in the owner's folder meanwhile.
commit=$(git rev-parse main); tree=$(cd "$d/.." && pwd)/cc-gate
[ -d "$tree" ] || git worktree add -q --detach "$tree" "$commit"
git -C "$tree" checkout -q --detach -f "$commit"; git -C "$tree" clean -fdq; cd "$tree"
for step in "${steps[@]}"; do
  s=$(date +%s); passed=1; "$d/busy.sh" python3 -m ziglang build $step > /tmp/gate.log 2>&1 || passed=0
  # Page faults alone, once: a machine short of memory took pages back. Twice is a fault of ours.
  if [ $passed = 0 ] && [ "$step" = hotpath ] && ! grep '^FAIL' /tmp/gate.log | grep -qv '^FAIL faults/'; then
    echo "again: $(grep -c '^FAIL' /tmp/gate.log) page-fault checks"; "$d/busy.sh" python3 -m ziglang build $step > /tmp/gate.log 2>&1 && passed=1
  fi
  [ $passed = 1 ] || { tail -60 /tmp/gate.log; echo "FAILED: $step"; exit 4; }
  echo "ok $step $(($(date +%s) - s)) s"
done
# The netlists whose answers are known, on every model: no verdict may get worse than research/frontend/verdicts.tsv.
suite=/home/omare/Documents/Projects/Ongoing/spice-work/conformance/tests/netlist
if [ ${#steps[@]} -gt 1 ] && [ -e research/frontend/corpus.py ]; then
  s=$(date +%s)
  "$d/busy.sh" python3 -m ziglang build programs -Dmodels=all > /tmp/gate.log 2>&1 && "$d/busy.sh" python3 -I research/frontend/corpus.py zig-out/bin/circuit-spice "$suite" known=research/frontend/verdicts.tsv > /tmp/gate.log 2>&1 \
    || { tail -60 /tmp/gate.log; echo "FAILED: corpus"; exit 4; }
  grep '^better' /tmp/gate.log | cut -c1-160 || true; echo "ok corpus $(($(date +%s) - s)) s: $(tail -1 /tmp/gate.log)"
fi
python3 tools/check_style.py src tests bench tools build build.zig
[ "$(git rev-parse HEAD)" = "$commit" ] && [ -z "$(git status --porcelain -uno)" ] || { echo "the gate's own tree changed"; exit 7; }
git push -q github "$commit:refs/heads/main" && git fetch -q origin && echo "pushed $(git log --oneline -1)"
"$d/gc.sh" || true
