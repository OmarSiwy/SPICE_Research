#!/bin/bash
# pairs.py counts on circuits of own.py's and unseen2.py's lists, their references made first (build/remote.sh starts it from research/testbed):
#   ../held/unseen.sh <case>...      the program's own choice against the exact solver: steps, iterations, added error
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd);
mkdir -p /tmp/decks
{
  for case in "$@"; do
    case $case in
    u_*) (cd "$here/../campaign/evaluations" && python3 own.py make "$case") ;;
    v_*) (cd "$here/../campaign/matrix" && python3 -c 'import sys, os, unseen2 as u; u.cases.RECORD = os.path.join(u.cases.DATA, "unseen2.json"); u.cases.make(sys.argv[1], False, {})' "$case") ;;
    gpio*|mgmt*|digital*|caravel*) bash "$here/../campaign/iterations/layout_cases.sh" "$case"; python3 -I "$here/decks.py" /tmp/decks "$case" ;;
    esac
  done
  (cd "$root/research/vs-ngspice" && python3 -m ziglang build --cache-dir "$root/.zig-cache" -j4 -Drelease --prefix zig-out/release)
} > /tmp/unseen.log 2>&1 || { tail -60 /tmp/unseen.log; exit 1; }
python3 "$here/pairs.py" counts "$root/research/vs-ngspice/zig-out/release/bin/vs-driver" decks=/tmp/decks "$@"
