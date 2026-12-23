#!/bin/bash
# at.sh <commit> <name> [zig options]: vs-driver of a commit, ReleaseFast, into bin/<name>; built in a worktree of its own,
# so that no edit of yours gets into it while the build waits.
set -e
work=$(cd "$(dirname "$0")/.." && pwd); repo=/home/omare/Documents/Projects/Ongoing/SPICE_Research
commit=$(git -C "$repo" rev-parse --verify "$1^{commit}"); name=$2; shift 2
tree=$work/at-$name; [ -d "$tree" ] || git -C "$repo" worktree add -q --detach "$tree" "$commit"
git -C "$tree" checkout -q --detach "$commit"
export PATH=/home/omare/Documents/Projects/Ongoing/spice-work/venv/bin:$PATH ZIG_LOCAL_CACHE_DIR=$repo/.zig-cache
(cd "$tree" && "$work/build/busy.sh" python3 -m ziglang build vs-driver -Doptimize=ReleaseFast --prefix "$work/bin/$name" "$@")
git -C "$repo" worktree remove --force "$tree"; echo "bin/$name is $(git -C "$repo" log -1 --format='%h %s' "$commit" | cut -c1-90)"
