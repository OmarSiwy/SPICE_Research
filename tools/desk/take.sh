#!/bin/bash
# take.sh <branch> "<message>"   the lead's merge into the batch checked out in this worktree: stops at a conflict with everything as git left it,
#                                drops the older of two log lines (newest.py), checks records, style and markers. Nothing is committed after a conflict.
set -uo pipefail; d=$(cd "$(dirname "$0")" && pwd)
[ -z "$(git status --porcelain -uno)" ] || { echo "not clean"; exit 1; }
git merge -q --no-ff -m "$2" "$1" > /tmp/take.out 2>&1 || { echo "CONFLICT, nothing committed:"; git diff --name-only --diff-filter=U; exit 2; }
python3 "$d/newest.py" && git commit -qam "Log: the older lines of a merge"
! git grep -nE '^(<<<<<<<|>>>>>>>)( |$)' -- . || { echo "conflict markers"; exit 3; }
python3 docs/research/check.py && python3 tools/check_style.py src tests bench tools build build.zig || exit 4
echo "$1 $(git log -1 --format=%h "$1") in $(git branch --show-current) $(git log -1 --format=%h): records and style clean"
