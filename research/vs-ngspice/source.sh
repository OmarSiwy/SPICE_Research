#!/bin/bash
# source.sh <folder>: the sources of the ngspice release this repository is judged by, 47, ready to configure there.
# Scripts name the release here alone; for Nix flake.nix does. Before 23 December 2026 it was 45.2 (724dc77): older records say so.
set -euo pipefail
git clone -q https://github.com/ngspice/ngspice "$1"
git -C "$1" checkout -q a80f6e3e95d51534905b1f23410a951802666656          # the tag ngspice-47
# As released it does not compile without XSPICE: a warning names an option that only XSPICE declares.
sed -i '/^#else$/{N;/OPT_ENH_RSHUNT/{N;N;N;s/.*/#endif/}}' "$1/src/spicelib/analysis/cktsopt.c"
cd "$1" && ./autogen.sh
