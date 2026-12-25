#!/bin/bash
# Counting runs of the testbed on GitHub's runners (4 cores a job, no minute limit). Counts only, never times.
#   remote.sh start <branch> <name> '<command>' ['<command>' ...]
#        pushes <branch>'s last commit, with main's runner files and the commands on top, as run/<name>; each command is
#        its own job, run in research/testbed. Reusing a name replaces its run. Everything pushed is public.
#   remote.sh show <name>            the jobs of its last run and what each command printed
#   remote.sh get  <name> <folder>   the files each command made or changed under research/, unpacked into <folder>
set -euo pipefail
cd /home/claude/work/circuit-core; R=repos/OmarSiwy/SPICE_Research
[ $# -ge 2 ] || { sed -n '2,8p' "$0"; exit 2; }
# The run of the branch's present tip: right after a start the newest run GitHub lists is still the one before.
last_run() {
  tip=$(git ls-remote github "refs/heads/run/$1" | cut -f1)
  [ -z "$tip" ] || gh api "$R/actions/runs?head_sha=$tip&per_page=1" --jq '.workflow_runs[0].id // empty'
}
jobs_of() { gh api "$R/actions/runs/$1/jobs?per_page=100" --jq '.jobs[] | "\(.id) \(.name) \(.conclusion // .status)"'; }
log_of() { gh api "$R/actions/jobs/$1/logs" 2>/dev/null | sed -E 's/^\xEF?\xBB?\xBF?[0-9T:.-]+Z //'; }
case $1 in
start)
  [ $# -ge 4 ] || { sed -n '3p' "$0"; exit 2; }
  b=$2 name=$3; shift 3
  [[ $name =~ ^[A-Za-z0-9._-]+$ ]] || { echo "refused: a name is letters, digits, dot, dash"; exit 2; }
  [ -e /home/claude/work/build/PUBLIC_OK ] || { echo "refused: PUBLIC_OK is gone"; exit 3; }
  from=main; git cat-file -e main:research/testbed/remote/setup.sh 2>/dev/null || from=remote
  git cat-file -e "$b:research/testbed/run.py" 2>/dev/null || { echo "refused: $b has no testbed"; exit 4; }
  big=$(git diff --name-only --diff-filter=A "main...$b" | while read -r f; do [ "$(git cat-file -s "$b:$f" 2>/dev/null || echo 0)" -lt 5000000 ] || echo "$f"; done)
  [ -z "$big" ] || { echo "refused: files over 5 MB would be published: $big"; exit 4; }
  i=$(mktemp -u); export GIT_INDEX_FILE=$i; git read-tree "$b"
  # Main's runner files go on top, except in a folder that the branch itself has changed.
  base=$(git merge-base main "$b")
  for part in .github/workflows/testbed.yml research/testbed/remote research/testbed/model research/testbed/sky130.py research/testbed/matrices.json; do
    if ! git cat-file -e "$b:$part" 2>/dev/null || git diff --quiet "$base" "$b" -- "$part"; then git ls-tree -r "$from" -- "$part" | git update-index --index-info; else echo "the branch's own $part"; fi
  done
  list=$(python3 -c 'import json,sys; print(json.dumps([{"index": k + 1, "run": c} for k, c in enumerate(sys.argv[1:])]))' "$@")
  git update-index --add --cacheinfo "100644,$(git hash-object -w --stdin <<< "$list"),research/testbed/remote/commands.json"
  c=$(git commit-tree "$(git write-tree)" -p "$b" -m "run $name for $b $(git rev-parse --short "$b") at $(date -u +%H:%M:%S)"); rm -f "$i"; unset GIT_INDEX_FILE
  git push -q github "+$c:refs/heads/run/$name" 2>&1 | grep -E "rejected|error:" || true
  git ls-remote github "refs/heads/run/$name" | grep -q "$c" && echo "started run/$name for $b $(git rev-parse --short "$b"): $# job(s)" ;;
show)
  id=$(last_run "$2"); [ -n "$id" ] || { echo "no run yet"; exit 0; }
  gh api "$R/actions/runs/$id" --jq '"\(.head_commit.message) | \(.status) \(.conclusion // "")"'
  jobs_of "$id" | while read -r job title state; do
    echo "--- job $title: $state"
    case $title:$state in
      data:success) log_of "$job" | grep -E '^(cases|matrices): |^every count' || true ;;
      *:queued|*:in_progress|*:waiting|*:pending|*:skipped) ;;
      data:*) log_of "$job" | grep -vE '^(\[command\]|##\[(group|endgroup)|\x1b\[36)' | tail -60 ;;
      *) log_of "$job" | sed -n '/^=== command/,/^=== exit/p' | grep . || log_of "$job" | tail -40 ;;
    esac
  done ;;
get)
  [ $# -eq 3 ] || { sed -n '7p' "$0"; exit 2; }
  id=$(last_run "$2"); [ -n "$id" ] || { echo "no run yet"; exit 0; }
  mkdir -p "$3"
  jobs_of "$id" | while read -r job title state; do
    block=$(log_of "$job" | sed -n '/^=== records$/,/^=== end of records$/p' | sed '1d;$d')
    [ -z "$block" ] || base64 -d <<< "$block" | tar xzv -C "$3" --no-same-owner
  done ;;
*) sed -n '2,8p' "$0"; exit 2 ;;
esac
