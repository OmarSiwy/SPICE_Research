#!/bin/bash
# VerA's whole `zig build test` on a runner of GitHub's: a published commit, with fork.patch on top when asked.
#   run.sh <commit> [patch]
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
sudo rm -rf /usr/share/dotnet /opt/ghc /usr/local/lib/android /opt/hostedtoolcache/CodeQL
sudo mkdir -p /mnt/vera /usr/local/bin; sudo chown "$USER" /mnt/vera; df -h / /mnt | cat
sudo ln -sf "$(python3 -c 'import os, ziglang; print(os.path.join(os.path.dirname(ziglang.__file__), "zig"))')" /usr/local/bin/zig
zig version
git clone -q https://github.com/Scouren/VerA /mnt/vera/src || exit 1
cd /mnt/vera/src && git checkout -q "$1" || exit 1
git submodule update -q --init --depth 1 || exit 1
[ -z "${2:-}" ] || git apply --index "$here/fork.patch" || exit 1
echo "commit $(git rev-parse HEAD), tree $(git write-tree)"
zig build test > /tmp/test.log 2>&1; code=$?
echo "zig build test: exit $code"
grep -E "Build Summary|tests? passed" /tmp/test.log | tail -3
echo "--- steps that failed"; grep -E "^ *(\+|\|)[- ].*(failure|errors?|crashed|exited|fail\b)" /tmp/test.log | cut -c1-200 | sort -u | head -60
echo "--- errors"; grep -E "error:|FAIL" /tmp/test.log | cut -c1-260 | sort | uniq -c | sort -rn | head -60
echo "--- end of the log"; tail -n 30 /tmp/test.log | cut -c1-300
df -h / /mnt | cat; du -sh .zig-cache; exit $code
