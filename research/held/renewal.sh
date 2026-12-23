#!/bin/bash
# renewal.py on one of GitHub's runners (build/remote.sh starts it from research/testbed): ../held/renewal.sh <renewal.py's arguments after the driver>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd)
export MATRIX_DATA=${TESTBED_DATA:-/home/claude/work/testbed-data}
{
  case=${1%%[@^]*}
  bash "$root/research/campaign/iterations/layout_cases.sh" "$case"
  (cd "$root/research/vs-ngspice" && python3 -m ziglang build --cache-dir "$root/.zig-cache" -j4 -Drelease --prefix zig-out/release)
} > /tmp/renewal.log 2>&1 || { tail -60 /tmp/renewal.log; exit 1; }
lscpu | grep "Model name"
python3 "$here/renewal.py" "$root/research/vs-ngspice/zig-out/release/bin/vs-driver" "$@"
