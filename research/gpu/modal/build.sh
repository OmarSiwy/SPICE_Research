#!/bin/bash
# The core built on a Modal CPU sandbox, for the cards: the archive's chunks
# and patches on the volume in; the oracle program (ReleaseFast and Debug)
# and the calibration program (ReleaseFast), for x86-64-v3 so that any card
# host runs them, on the volume out. Every line of output goes to the log on
# the volume. Args: TAG SHA256 [PATCH...]
set -u
TAG=$1; EXPECTED=$2; shift 2
V=/vol
mkdir -p "$V/logs" "$V/bin-$TAG"
exec >>"$V/logs/build-$TAG.log" 2>&1
echo "=== start $(date -u +%FT%TZ) tag=$TAG"
nproc; free -g | head -2
cat "$V"/src/chunk-* | base64 -d > /tmp/core.tar.xz
ACTUAL=$(sha256sum /tmp/core.tar.xz | cut -d' ' -f1)
echo "sha256 $ACTUAL"
[ "$ACTUAL" = "$EXPECTED" ] || { echo "FATAL archive hash differs from the local one"; exit 3; }
rm -rf /tmp/core && mkdir -p /tmp/core && tar -xJf /tmp/core.tar.xz -C /tmp/core
cd /tmp/core
for patch in "$@"; do
    echo "patch $patch $(sha256sum "$V/src/$patch" | cut -d' ' -f1)"
    patch -p1 --no-backup-if-mismatch < "$V/src/$patch" || { echo "FATAL patch $patch"; exit 4; }
done
# The globbed registries' directories, which this archive leaves out: their
# modules are not compiled by the steps below, but the build lists them.
mkdir -p src/analysis src/technique bench tests/registry/techniques tests/registry/analyses \
    tests/registry/technique_missing tests/registry/analysis_wrong tests/registry/analysis_signature \
    tests/registry/analysis_unlinked tests/registry/case_missing tests/registry/case_signature
export ZIG_GLOBAL_CACHE_DIR=/tmp/zg ZIG_LOCAL_CACHE_DIR=/tmp/zc
python3 -m ziglang version
OPTIONS="-Dcpu=x86_64_v3 -Dmodels=diode -j16"
T0=$(date +%s)
python3 -m ziglang build oracle calibrate -Doptimize=ReleaseFast $OPTIONS -- size=quick commit="$TAG" out=/tmp/quick.zon
RC=$?
echo "=== fast rc=$RC after $(( $(date +%s) - T0 )) s"
[ $RC -eq 0 ] || exit 5
cp zig-out/bin/gpu-oracle "$V/bin-$TAG/gpu-oracle-fast"
cp zig-out/bin/circuit-core-calibrate "$V/bin-$TAG/"
cp /tmp/quick.zon "$V/bin-$TAG/build-host-quick.zon"
python3 -m ziglang build oracle -Doptimize=Debug $OPTIONS
RC=$?
echo "=== debug rc=$RC after $(( $(date +%s) - T0 )) s"
[ $RC -eq 0 ] || exit 6
cp zig-out/bin/gpu-oracle "$V/bin-$TAG/gpu-oracle-debug"
ls -la "$V/bin-$TAG"
sha256sum "$V/bin-$TAG"/*
echo "BUILD-OK $TAG $(date -u +%FT%TZ)"
