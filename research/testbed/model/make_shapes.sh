#!/bin/bash
# Writes shapes/folded.shape and shapes/flags.shape from the cards of bench/cards. Needed only when those cards change.
#   make_shapes.sh <folder of public.sh, with vera-src and bsim4va.zig> <checkout that has src/device/vera/shape.zig (branch vera)>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
folder=$(cd "$1" && pwd) tree=$(cd "$2" && pwd)
mkdir -p "$here/shapes"
card() { echo ".{ .parameters = @import(\"bsim4_$1.zon\").parameters, .geometry = .{ $2 } },"; }
size() { echo ".{ .name = \"$1\", .value = $2 }"; }
for shape in folded flags; do
  w=$(mktemp -d); cp "$tree"/bench/cards/*.zon "$w"
  if [ $shape = folded ]; then      # the bench's own two sizes: constant to the last bit
    n="$(size ad 0.1e-12), $(size as 0.1e-12), $(size pd 1.3e-6), $(size ps 1.3e-6), $(size w 0.4e-6), $(size l 0.1e-6)"
    p="$(size ad 0.2e-12), $(size as 0.2e-12), $(size pd 2.1e-6), $(size ps 2.1e-6), $(size w 0.8e-6), $(size l 0.1e-6)"
  else                              # another area: what differs between cards stays a constant of the card
    n="$(size w 0.4e-6), $(size l 0.1e-6)" p=$n
  fi
  { echo 'pub const units = true;'; echo 'pub const reference = "s";'; echo 'pub const cards = .{'; card nch "$n"; card pch "$p"; echo '};'; } > "$w/shape.zig"
  python3 -m ziglang build-exe -ODebug --dep contract --dep vera_abi --dep shape --dep generated "-Mroot=$tree/src/device/vera/shape.zig" "-Mcontract=$folder/vera-src/lib/contract.zig" \
    "-Mvera_abi=$tree/src/device/vera/abi.zig" "-Mshape=$w/shape.zig" --dep contract "-Mgenerated=$folder/bsim4va.zig" --cache-dir "$w/cache" "-femit-bin=$w/dump"
  "$w/dump" > "$here/shapes/$shape.shape"
done
wc -l "$here"/shapes/*.shape
