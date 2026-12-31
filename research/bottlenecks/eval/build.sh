#!/bin/sh
# Builds eval_bench for one production model: copies the library's sources
# (src/device/vera) beside the bench so they belong to its module, writes the
# options module, and compiles ReleaseFast for the host, as the model
# library is compiled.
# EVAL_TARGET (e.g. "-target x86_64-linux -mcpu=x86_64_v3", for valgrind) and
# EVAL_SUFFIX (appended to the binary name) are optional.
# Usage: build.sh MODEL GENERATED_ZIG CARD_ZON SIGN SUPPLY [GEOMETRY_ZIG_LITERAL]
# Run from the worktree root. Output: research/bottlenecks/eval/out/eval_MODEL
set -e
model=$1; generated=$2; card=$3; sign=$4; supply=$5
geometry=${6:-'&.{}'}
here=research/bottlenecks/eval
work=$here/out/$model
mkdir -p $work/vera
cp src/device/vera/evaluate.zig src/device/vera/card.zig src/device/vera/tables.zig $work/vera/
cp $here/eval_bench.zig $work/eval_bench.zig
cp $card $work/card.zon
cat > $work/options.zig <<OPT
pub const name = "$model";
pub const Parameter = struct { name: []const u8, value: f64 };
pub const CardFile = struct { model: []const u8, deck: []const u8 = "", deck_sha256: []const u8 = "", line: []const u8 = "", source: []const u8 = "", parameters: []const Parameter };
pub const card: CardFile = @import("card.zon");
pub const geometry: []const Parameter = $geometry;
pub const sign: f64 = $sign;
pub const supply: f64 = $supply;
OPT
pkg=$(ls -d zig-pkg/vera-*)
python3 -m ziglang build-exe -OReleaseFast ${EVAL_TARGET:-} \
  --dep contract --dep vera_abi --dep generated --dep options -Mroot=$work/eval_bench.zig \
  -Mcontract=$pkg/lib/contract.zig \
  -Mvera_abi=src/device/vera/abi.zig \
  --dep contract -Mgenerated=$generated \
  -Moptions=$work/options.zig \
  -femit-bin=$here/out/eval_$model${EVAL_SUFFIX:-}
