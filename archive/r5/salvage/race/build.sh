#!/bin/sh
# race/build.sh <root> <out>: one driver over ESpice's solver and ours; no edit to either tree.
S=/home/claude/work/r5/salvage; G=$S/ours/zig-pkg/gompute-1.4.0-YJVc1u9XCABbNS2dh8sfuPWORX_ZA35Qhvv0OfKSBIil; O=${OURS:-$S/ours/factor}
mkdir -p $S/bin
exec python3 -m ziglang build-exe -OReleaseFast -mcpu=native -lc --cache-dir $S/zc --name $2 -femit-bin=$S/bin/$2 \
 --dep core --dep exec --dep solver --dep es_solver --dep es_core -Mroot=$S/race/$1 \
 -Mcore=$O/src/core/root.zig \
 --dep core --dep gompute=gompute1 -Mexec=$O/src/exec/root.zig \
 --dep core -Mevents=$O/src/events/root.zig \
 --dep core --dep exec --dep events -Msolver=$O/src/solver/root.zig \
 --dep gompute_kernels -Mgompute1=$G/src/root.zig \
 --dep core=es_core --dep build_options=es_options --dep gompute=gompute2 -Mes_solver=$S/es/src/solver/root.zig \
 -Mes_core=$S/es/src/core/root.zig -Mes_options=$S/race/es_options.zig \
 --dep gompute_kernels -Mgompute2=$S/deps/gompute/src/root.zig -Mgompute_kernels=$S/race/empty.zig
