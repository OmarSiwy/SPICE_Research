#!/bin/sh
# Builds widths.zig for one production model: copies the library's sources
# (src/vera) beside the bench so they belong to its module, writes the
# options module, and compiles ReleaseFast for the host, as the model
# library is compiled. Run from the worktree root, under the shared lock.
# Usage: build.sh MODEL GENERATED_ZIG CARD_ZON SIGN SUPPLY [GEOMETRY_ZIG_LITERAL]
# Output: research/vera/out/widths_MODEL
set -e
model=$1; generated=$2; card=$3; sign=$4; supply=$5
geometry=${6:-'&.{}'}
here=research/vera
work=$here/out/$model
mkdir -p $work/vera
cp src/vera/evaluate.zig src/vera/card.zig src/vera/tables.zig $work/vera/
cp $here/widths.zig $work/widths.zig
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
python3 -m ziglang build-exe -OReleaseFast -j1 \
  --dep contract --dep vera_abi --dep generated --dep options -Mroot=$work/widths.zig \
  -Mcontract=../vera-fork/lib/contract.zig \
  -Mvera_abi=src/vera/abi.zig \
  --dep contract -Mgenerated=$generated \
  -Moptions=$work/options.zig \
  -femit-bin=$here/out/widths_$model
