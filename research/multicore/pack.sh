#!/bin/bash
# The archive the Modal container builds from, as base64 chunks the Modal
# tools carry inline (the shell here cannot reach Modal): at COMMIT, the paths
# the drivers of research/vs-ngspice and the calibration compile (build.zig,
# build.zig.zon, build/, src/, bench/, tools/calibrate.zig, the driver's four
# files); every comment-only
# line and top-level test block of the Zig and ZON files blanked (strip.py,
# line numbers kept); packed in a fixed order and compressed. The four
# production models are fetched by the container from ESpice on GitHub and
# checked against models.sha256; MODELS=1 packs them in instead. The scripts
# of research/multicore/ travel apart, as text (launch.py `script`), so a
# fix to one never resends the archive.
# Args: COMMIT OUT_DIR. Prints the archive's sha256 and each chunk's size and
# the first 16 hex digits of its sha256.
set -eu
COMMIT=$1; OUT=$2
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(git -C "$HERE" rev-parse --show-toplevel)
rm -rf "$OUT" && mkdir -p "$OUT/tree" "$OUT/chunks"
git -C "$REPO" archive "$COMMIT" --format=tar -- build.zig build.zig.zon build src bench tools/calibrate.zig \
    research/vs-ngspice/build.zig research/vs-ngspice/build.zig.zon research/vs-ngspice/driver.zig \
    research/vs-ngspice/compare.py | tar -xf - -C "$OUT/tree"
if [ "${MODELS:-0}" = 1 ]; then
    mkdir -p "$OUT/tree/models"
    for file in bsim4va diode mos1 psp103; do cp "$REPO/models/$file.va" "$OUT/tree/models/"; done
fi
python3 -I "$HERE/strip.py" "$OUT/tree"
echo "$COMMIT" >"$OUT/tree/COMMIT"
tar --sort=name --owner=0 --group=0 --numeric-owner --mtime='2026-12-21 00:00Z' -C "$OUT/tree" -cf - . | xz -9e >"$OUT/core.tar.xz"
sha256sum "$OUT/core.tar.xz"
base64 -w0 "$OUT/core.tar.xz" | split -b 24000 -d -a 2 - "$OUT/chunks/c"
for chunk in "$OUT"/chunks/*; do echo "$(basename "$chunk") $(wc -c <"$chunk") $(sha256sum <"$chunk" | cut -c1-16)"; done
