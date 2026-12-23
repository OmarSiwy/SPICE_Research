#!/bin/sh
# Builds what research/vs-ngspice/compare.py runs from the core of this worktree.
set -e
here=$(cd "$(dirname "$0")" && pwd); cd "$here/../.."
build() { python3 -m ziglang build vs-driver vs-planes -Doptimize=ReleaseFast "$@"; }
build --prefix "$here/zig-out/release"                         # the probe out
build -Dprobe=true --prefix "$here/zig-out/release-probe"      # the same with the probe in: regions and counts
# The same bsim4va.va as an OSDI library for ngspice's `pre_osdi`, by the VerA the core pins, ReleaseFast.
cache=${ZIG_LOCAL_CACHE_DIR:-.zig-cache}
vera=$(ls -t "$cache"/o/*/vera | head -1)
mkdir -p "$here/zig-out/osdi"
"$vera" --emit-osdi --allow=W0650 --allow=W0651 --allow=W0850 --color=never --display=drop \
    --zig "$(python3 -c 'import ziglang, os; print(os.path.join(os.path.dirname(ziglang.__file__), "zig"))')" \
    -I models models/bsim4va.va -o "$here/zig-out/osdi/bsim4va.osdi"
