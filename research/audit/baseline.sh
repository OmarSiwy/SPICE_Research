#!/usr/bin/env bash
# baseline.sh <commit> <file>: builds both programs of a commit, every model in them, in a worktree of its own, and records what the speed ledger holds later builds against. The file names the commit.
# A build that is judged by it must have the same models (`-Dmodels=all`). $BUSY runs each step where others work too (busy.sh); CUDA_VISIBLE_DEVICES=0 records the card's lines as well.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); commit=$(git -C "$here" rev-parse --verify "$1^{commit}"); file=$(realpath -m "$2"); work=${LEDGER_WORK:-$(mktemp -d)}; tree=$work/ledger-tree; build=$work/ledger-build
run=${BUSY:+$BUSY}; rm -rf "$build"; [ ! -d "$tree" ] || git -C "$here" worktree remove "$tree"
git -C "$here" worktree add -q --detach "$tree" "$commit"; cd "$tree"
$run python3 -m ziglang build vs-driver -Doptimize=ReleaseFast -Dmodels=all --prefix "$build" < /dev/null
$run python3 -m ziglang build programs -Dmodels=all --prefix "$build" < /dev/null
cd "$here"; git worktree remove "$tree"; echo "$commit" > "$build/commit"
$run python3 "$here/ledger.py" record "$build" > "$file.new" < /dev/null && mv "$file.new" "$file"
python3 -I -c 'import json, sys; kept = json.load(open(sys.argv[1])); print(len(kept["lines"]), "lines of", kept["commit"], "in", sys.argv[1])' "$file"
