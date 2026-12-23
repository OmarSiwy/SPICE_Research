#!/bin/bash
# Release programs for THIS machine's processor, compiled on GitHub (no lock, no queue here).
#   program.sh start <branch> <name> <folder> '<build arguments>' <file> [<file> ...]
#        folder: where build.zig is, from the repository's root ("." or research/vs-ngspice); files: from that folder
#        example: program.sh start window win1 research/vs-ngspice '-Drelease --prefix zig-out/release' zig-out/release/bin/vs-driver
#   program.sh show <name>           how far it is; on a failure, the end of its log
#   program.sh get  <name> <into>    the files, digests checked, under the folder <into> (use a new one: binaries are for timing)
# The programs are stripped. Everything pushed is public. Say in your record that the program was built this way, with the commit.
set -euo pipefail
cd /home/claude/work/circuit-core; R=repos/OmarSiwy/SPICE_Research
[ $# -ge 2 ] || { sed -n '2,9p' "$0"; exit 2; }
job() {
  tip=$(git ls-remote github "refs/heads/program/$1" | cut -f1); [ -n "$tip" ] || { echo "no such program" >&2; exit 1; }
  id=$(gh api "$R/actions/runs?head_sha=$tip&per_page=1" --jq '.workflow_runs[0].id // empty'); [ -n "$id" ] || { echo "queued" >&2; exit 0; }
  gh api "$R/actions/runs/$id/jobs" --jq '.jobs[0] | "\(.id) \(.conclusion // .status)"'
}
log_of() { gh api "$R/actions/jobs/$1/logs" | sed -E 's/^\xEF?\xBB?\xBF?[0-9T:.-]+Z //'; }
case $1 in
start)
  [ $# -ge 6 ] || { sed -n '3p' "$0"; exit 2; }
  b=$2 name=$3 folder=$4 args=$5; shift 5
  [[ $name =~ ^[A-Za-z0-9._-]+$ ]] || { echo "refused: a name is letters, digits, dot, dash"; exit 2; }
  [ -e /home/claude/work/build/PUBLIC_OK ] || { echo "refused: PUBLIC_OK is gone"; exit 3; }
  json=$(python3 -c 'import json,shlex,sys; print(json.dumps({"folder": sys.argv[1], "args": shlex.split(sys.argv[2]), "files": sys.argv[3:]}))' "$folder" "$args" "$@")
  i=$(mktemp -u); export GIT_INDEX_FILE=$i; git read-tree "$b"
  git ls-tree -r main -- .github/workflows/program.yml tools/program.py | git update-index --index-info
  git update-index --add --cacheinfo "100644,$(git hash-object -w --stdin <<< "$json"),tools/program.json"
  git update-index --add --cacheinfo "100644,$(git hash-object -w /home/claude/work/build/host.cpu),tools/program.cpu"
  c=$(git commit-tree "$(git write-tree)" -p "$b" -m "program $name for $b $(git rev-parse --short "$b") at $(date -u +%H:%M:%S)"); rm -f "$i"; unset GIT_INDEX_FILE
  git push -q github "+$c:refs/heads/program/$name" 2>&1 | grep -E "rejected|error:" || true
  git ls-remote github "refs/heads/program/$name" | grep -q "$c" && echo "started program/$name for $b $(git rev-parse --short "$b")" ;;
show)
  read -r id state <<< "$(job "$2")"; echo "$state"
  case $state in failure|cancelled|timed_out) log_of "$id" | grep -vE '^(\[command\]|##\[(group|endgroup))' | tail -40 | cut -c1-300 ;; esac ;;
get)
  [ $# -eq 3 ] || { sed -n '7p' "$0"; exit 2; }
  read -r id state <<< "$(job "$2")"; [ "$state" = success ] || { echo "$state"; exit 1; }
  log_of "$id" | python3 tools/program.py unpack "$3" ;;
*) sed -n '2,9p' "$0"; exit 2 ;;
esac
