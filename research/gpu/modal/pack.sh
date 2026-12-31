#!/bin/bash
# The archive carried to the volume: the paths the oracle and the calibration
# compile, from `git archive` of a commit, every comment-only line of the Zig
# and ZON files blanked (line numbers kept; `strip.py`), packed in a fixed
# order and compressed, then its base64 split into chunks. Args: COMMIT OUT_DIR
set -eu
COMMIT=$1; OUT=$2
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(git -C "$HERE" rev-parse --show-toplevel)
rm -rf "$OUT" && mkdir -p "$OUT/tree" "$OUT/chunks"
git -C "$REPO" archive "$COMMIT" --format=tar -- build.zig build.zig.zon build src/base/core src/base/probe src/base/exec \
    src/base/events src/solver src/device src/device/vera src/device/kernel src/session/plan src/session/calibrate tests/gpu_oracle.zig \
    tools/calibrate.zig models/diode.va | tar -xf - -C "$OUT/tree"
python3 -I "$HERE/strip.py" "$OUT/tree"
tar --sort=name --owner=0 --group=0 --numeric-owner --mtime='2026-12-20 00:00Z' -C "$OUT/tree" -cf - . | xz -9e > "$OUT/core.tar.xz"
sha256sum "$OUT/core.tar.xz"
base64 -w0 "$OUT/core.tar.xz" | split -b 24000 -d -a 2 - "$OUT/chunks/c"
for chunk in "$OUT"/chunks/*; do echo "$(basename "$chunk") $(wc -c < "$chunk") $(sha256sum < "$chunk" | cut -c1-16)"; done
