#!/bin/bash
# merge.sh <commit> <message>: one merge into main, or nothing. Tables are merged row by row; any other conflict backs out.
set -euo pipefail
cd /home/claude/work/circuit-core; [ "$(git branch --show-current)" = main ] && [ -z "$(git status --short)" ] || { echo "main is not clean"; exit 1; }
git log --format='  brings %h %s' main.."$1" | grep -v ' Merge ' | cut -c1-150; git diff --shortstat main..."$1" -- src | sed 's/^/  in src: /'
[ "${YES:-}" ] || { echo "read the list, then run again with YES=1"; exit 0; }
if ! git merge --no-ff --no-commit "$1" >/tmp/lead/m.txt 2>&1; then
  for f in $(git diff --name-only --diff-filter=U); do
    case $f in *.tsv) python3 /home/claude/work/build/rows.py "$f"; git add "$f";; *) grep -nE '^(<<<<<<<|=======$|>>>>>>>)' "$f" | sed "s|^|$f:|" || true;; esac
  done
  if [ -n "$(git diff --name-only --diff-filter=U)" ]; then [ "${KEEP:-}" ] || git merge --abort; echo "CONFLICT: nothing merged"; exit 2; fi
fi
! git grep -nE '^(<<<<<<<|>>>>>>>) ' -- . || { git merge --abort; echo "markers left"; exit 3; }
git commit -qm "$2"; git log -1 --oneline
