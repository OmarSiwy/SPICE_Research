#!/bin/sh
# allocs.sh <binary>: allocations and page faults of every analysis at scale 1 and 2 (one worker), one line each
cd /home/claude/work/r5/audit-loops; B=${1:-bin/native/bin/loops-driver}
one() { n=$1; shift; timeout 600 nice $B "$@" > /tmp/al.txt 2>&1 || echo "$n FAILED $(tail -1 /tmp/al.txt)"; grep -E "^run [01] |iterations_total|refused" /tmp/al.txt | sed "s|^|$n |"; cp /tmp/al.txt logs/alloc_$(echo $n | tr ' /' '__').txt; }
for s in 1 2; do
for c in tran_chain_100 tran_chain_1k tran_post_200 tran_post_2k dc_sweep_64 dc_sweep_1024 ac_cs_1001 ac_amp_100; do one "$c s$s" desc/$c - workers=1 repeats=2 scale=$s; done
one "tran_chain_10k_short s$s" desc/tran_chain_10k_short - workers=1 repeats=2 scale=$s
for a in noise sp sens tf pz; do one "$a s$s" desc/ac_amp_100 - workers=1 repeats=2 ask=$a out=60 src=1 scale=$s; done
for a in pss pac pnoise; do one "$a s$s" desc/tran_chain_100 - workers=1 repeats=2 ask=$a out=10 src=1 scale=$s; done
for k in mixed_signal_counter two_time_scales tran_prelayout_sweep; do one "$k s$s" case:$k - workers=1 repeats=2 scale=$s; done
done
for c in op_chain_100 op_chain_1k op_chain_10k op_mesh_1k; do one "$c s1" desc/$c - workers=1 repeats=2; done
for k in periodic_steady_state harmonic_balance noise_one_instant ensemble_op dc_sweep ac_sweep; do one "$k s1" case:$k - workers=1 repeats=2; done
