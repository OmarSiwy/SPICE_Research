#!/bin/bash
# The analyses the 13 cases do not cover, and allocation deltas (N against 2N), one process each.
A=/home/claude/work/r5/audit-linear; H=$A/bin/hp-native/bin/hotpath-linear; mkdir -p $A/logs/cover
r() { n=$1; shift; [ -s $A/logs/cover/$n.log ] && return; timeout 60 $H case "$@" sites=1 > $A/logs/cover/$n.log 2>&1 || echo "rc $?" >> $A/logs/cover/$n.log; }
C=$A/cases
for p in 20 40; do
r noise_100.$p $C/ac_amp_100.txt noise source=1 output=101 points=$p start=1e6 stop=1e11
r noise_1k.$p $C/amp_1k.txt noise source=1 output=1001 points=$p start=1e6 stop=1e11
r sp_100.$p $C/ac_amp_100.txt sp source=0 source2=1 points=$p start=1e6 stop=1e11
r sp_1k.$p $C/amp_1k.txt sp source=0 source2=1 points=$p start=1e6 stop=1e11
r ac_1k.$p $C/amp_1k.txt ac source=1 points=$p start=1e6 stop=1e11
r ac_100.$p $C/ac_amp_100.txt ac source=1 points=$p start=1e6 stop=1e11
done
r tf_1k $C/amp_1k.txt tf source=1 output=1001
r sens_20 $C/amp_20.txt sens output=21
r sens_100 $C/ac_amp_100.txt sens output=101
r sensac_20 $C/amp_20.txt sens output=21 source=1 alternating=1 points=5 start=1e6 stop=1e9
r pz_20 $C/amp_20.txt pz source=1 output=21
r pz_100 $C/ac_amp_100.txt pz source=1 output=101
for s in 50 100; do r pss_20.$s $C/pulse_20.txt pss steps=$s; done
r pss_100 $C/pulse_100.txt pss steps=50
for h in 8 16; do r hb_20.$h $C/pulse_20.txt pss steady=harmonic_balance harmonics=$h; r pac_20.$h $C/pulse_20.txt pac steady=harmonic_balance harmonics=$h source=1 points=2 start=1e6 stop=1e8;  r pnoise_20.$h $C/pulse_20.txt pnoise steady=harmonic_balance harmonics=$h output=5 points=2 start=1e6 stop=1e8; done
r hb_100 $C/pulse_100.txt pss steady=harmonic_balance harmonics=16
for e in 1e-9 2e-9; do r tran_post_200.$e $C/tran_post_200.txt tran step=10e-12 stop=$e;  r tran_chain_100.$e $C/tran_chain_100.txt tran step=10e-12 stop=$e; done
for s in 0.02 0.01; do r dc_100.$s $C/dc_sweep_64.txt dc source=1 start=0 stop=1.2 step=$s; done
echo done
