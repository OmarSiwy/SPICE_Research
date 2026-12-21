#!/bin/sh
# Builds the three drivers of research/vs-ngspice/compare.py from the core of
# this worktree, one after another (-j1: 2 vCPUs, 7.5 GB). The cache is the
# worktree's own, so VerA's compiler is built once for the core and the driver.
set -e
cd "$(dirname "$0")"
[ -e zig-pkg ] || ln -s ../../zig-pkg zig-pkg
build() { python3 -m ziglang build --cache-dir ../../.zig-cache -j1 "$@"; }
build -Drelease --prefix zig-out/release                       # release: ReleaseFast, models inline, probe out
build -Drelease -Dprobe=true --prefix zig-out/release-probe    # the same with the probe in: regions and counts
build -Doptimize=ReleaseFast --prefix zig-out/development      # development: models from the precompiled library
# The same bsim4va.va as an OSDI library for ngspice's `pre_osdi`, by the
# VerA the core pins (built into this cache by the core's build), ReleaseFast.
vera=$(ls -t ../../.zig-cache/o/*/vera | head -1)
mkdir -p zig-out/osdi
"$vera" --emit-osdi --allow=W0650 --allow=W0651 --allow=W0850 --color=never --display=drop \
    --zig "$(python3 -c 'import ziglang, os; print(os.path.join(os.path.dirname(ziglang.__file__), "zig"))')" \
    -I ../../models ../../models/bsim4va.va -o zig-out/osdi/bsim4va.osdi
