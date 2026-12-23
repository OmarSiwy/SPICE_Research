#!/bin/bash
# One worker against two on the analyses of this scope: answers compared as bytes, times side by side.
A=/home/claude/work/r5/audit-linear; H=$A/bin/hp-native/bin/hotpath-linear; C=$A/cases
t() { n=$1; shift; for w in 1 2; do for i in 1 2 3; do $H case "$@" workers=$w 2>&1 | awk -F'\t' -v n=$n -v w=$w '/^run/{ns=$5} /^answer/{a=$2} /^region\t(factor|solve|output)/{r[$2]=$5} END{printf "%s\t%d\t%.2f\t%s\t%.2f\t%.2f\t%.2f\n",n,w,ns/1e6,a,r["factor"]/1e6,r["solve"]/1e6,r["output"]/1e6}'; done; done; }
t ac_1k $C/amp_1k.txt ac source=1 points=200 start=1e6 stop=1e11
t noise_1k $C/amp_1k.txt noise source=1 output=1001 points=200 start=1e6 stop=1e11
t sp_1k $C/amp_1k.txt sp source=1 source2=0 points=200 start=1e6 stop=1e11
t hb_100 $C/pulse_100.txt pss steady=harmonic_balance harmonics=16
t pss_100 $C/pulse_100.txt pss steps=50
t pac_20 $C/pulse_20.txt pac steady=harmonic_balance source=1 points=4 start=1e6 stop=1e8
t pnoise_20 $C/pulse_20.txt pnoise steady=harmonic_balance output=5 points=4 start=1e6 stop=1e8
t sens_1k $C/amp_1k.txt sens output=1001
t op_mesh $C/op_mesh_1k.txt given
t op_mesh_sparse $C/op_mesh_1k.txt given linear=sparse_lu
t tran_post_200 $C/tran_post_200.txt given
