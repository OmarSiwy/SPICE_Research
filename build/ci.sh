#!/bin/bash
# ci.sh start <branch>   push <branch>, and the same commit with main's gate files on top as check/<branch>
# ci.sh show  <branch>   its last run: each job, its seconds, and the text of a failure
set -eu; cd /home/claude/work/circuit-core; R=repos/OmarSiwy/SPICE_Research; b=$2
quiet() { "$@" 2>&1 | grep -E "rejected|error:" || true; }
case $1 in
start)
  # The owner said on 22 Dec that a public repository is fine: PUBLIC_OK.
  v=$(gh api "$R" --jq .visibility); [ "$v" = private ] || [ -e /home/claude/work/build/PUBLIC_OK ] || { echo "refused: the repository is $v"; exit 3; }
  if [ "$b" = main ]; then quiet git push -q github main; echo "pushed main $(git rev-parse --short main); its own push runs the gate"; exit; fi
  git show "$b:build.zig" | grep -q shared-cache || { echo "refused: $b lacks -Dshared-cache; merge main first"; exit 4; }
  i=$(mktemp -u); export GIT_INDEX_FILE=$i; git read-tree "$b"
  for f in .github/workflows/gate.yml tools/gate_step.sh; do git update-index --add --cacheinfo "100644,$(git rev-parse main:$f),$f"; done
  c=$(git commit-tree "$(git write-tree)" -p "$b" -m "gate for $b $(git rev-parse --short "$b") at $(date -u +%H:%M:%S)"); rm -f "$i"; unset GIT_INDEX_FILE
  quiet git push -q github "$b"; quiet git push -q github "+$c:refs/heads/check/$b"
  git ls-remote github "refs/heads/check/$b" | grep -q "$c" && echo "started check/$b for $(git rev-parse --short "$b")" ;;
show)
  ref=check/$b; [ "$b" != main ] || ref=main
  id=$(gh api "$R/actions/workflows/gate.yml/runs?branch=$ref&per_page=1" --jq '.workflow_runs[0].id'); [ -n "$id" ] && [ "$id" != null ] || { echo "no run yet"; exit 0; }
  gh api "$R/actions/runs/$id" --jq '"\(.head_commit.message) | \(.status) \(.conclusion)"'
  gh api "$R/actions/runs/$id/jobs?per_page=50" --jq '.jobs[]|"  \(.name): \(.conclusion // .status) \(if .completed_at and .started_at then ((.completed_at|fromdate)-(.started_at|fromdate)) else "" end) s"'
  for j in $(gh api "$R/actions/runs/$id/jobs?per_page=50" --jq '.jobs[]|select(.conclusion=="failure")|.id'); do gh api "$R/check-runs/$j/annotations" --jq '.[]|"\(.title): \(.message)"'; done ;;
esac
