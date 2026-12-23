#!/bin/bash
A=/home/claude/work/r5/audit-linear; H=$A/bin/hp-native/bin/hotpath-linear
N=""; for b in factor_columns solve_columns solve_transposed; do N="$N $b/real/L8/W8 $b/real/L64/W8 $b/real/L64/W64 $b/complex/L64/W8 $b/complex/L64/W64"; done
for c in ac_amp_100 amp_1k tran_post_2k; do for i in 1 2 3; do $H kernels $A/cases/$c.txt $N 2>&1 | grep ^kernel | sed "s/^/$c /"; done; done
