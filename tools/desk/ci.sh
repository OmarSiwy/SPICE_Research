#!/bin/bash
# ci.sh start <branch>   runs GitHub's gate on a branch's commit: check, test, test -Dprobe, ReleaseFast, bench and style, a machine each,
#                        some 27 minutes and nothing of this one. Pushes check/<branch> alone, with main's gate files on top.
# ci.sh show  <branch>   each job and its seconds, or the text of a failure. A run that has ended takes check/<branch> away again.
set -eu; cd /home/omare/Documents/Projects/Ongoing/SPICE_Research; R=repos/OmarSiwy/SPICE_Research; b=${2:?branch}
case $1 in
start)
  i=$(mktemp -u); export GIT_INDEX_FILE=$i; git read-tree "$b"
  for f in .github/workflows/gate.yml tools/gate_step.sh; do git update-index --add --cacheinfo "100644,$(git rev-parse "github/main:$f"),$f"; done
  c=$(git commit-tree "$(git write-tree)" -p "$b" -m "gate for $b $(git rev-parse --short "$b")"); rm -f "$i"; unset GIT_INDEX_FILE
  git push -q github "+$c:refs/heads/check/$b" 2>&1 | grep -E "rejected|error:" || echo "started check/$b for $(git rev-parse --short "$b")" ;;
show)
  id=$(gh api "$R/actions/workflows/gate.yml/runs?branch=check/$b&per_page=1" --jq '.workflow_runs[0].id'); [ -n "$id" ] && [ "$id" != null ] || { echo "no run yet"; exit 0; }
  gh api "$R/actions/runs/$id" --jq '"\(.head_commit.message) | \(.status) \(.conclusion)"' | tee /tmp/ci.$$
  gh api "$R/actions/runs/$id/jobs?per_page=50" --jq '.jobs[]|"  \(.name): \(.conclusion // .status) \(if .completed_at and .started_at then ((.completed_at|fromdate)-(.started_at|fromdate)) else "" end) s"'
  for j in $(gh api "$R/actions/runs/$id/jobs?per_page=50" --jq '.jobs[]|select(.conclusion=="failure")|.id'); do gh api "$R/check-runs/$j/annotations" --jq '.[]|"\(.title): \(.message)"'; done
  ! grep -q "| completed" /tmp/ci.$$ || git push -q github ":refs/heads/check/$b" 2> /tmp/ci.push || echo "check/$b is still on GitHub: $(tail -1 /tmp/ci.push)"; rm -f /tmp/ci.$$ ;;
*) echo "ci.sh start|show <branch>"; exit 2 ;;
esac
