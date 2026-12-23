#!/bin/sh
# bypass, operating-point baselines, step counts, fixtures, small analog decks. One process at a time.
cd /home/claude/work/r4/oracle
I=/home/claude/work/r4/oracle/ng-instr/ngspice
C=/home/claude/work/r4/oracle/conformance/tests/netlist
R="python3 -I scripts/run.py"
while ! grep -q BATCH2B_DONE raw/_batch2b.txt; do sleep 3; done
echo "### OP baselines (reference binary, op only)"
for d in opchain_50 opchain_200 opchain_1000 opchain_2000 opchain_10000 opchain_mid_50 opchain_mid_200 opchain_mid_1000 opchain_mid_2000 opchain_mid_10000 latch2 latch2_ns srlatch latcharray_100 latcharray_1000; do
  $R op_${d}_sp decks_op/$d.sp --mode op --timeout 300
  $R op_${d}_klu decks_op/$d.sp --mode op --opt klu --timeout 300
done
for s in 1k 10k; do for v in pre_ ""; do
  $R op_uns_${v}sram_${s}_sp decks_op/unseeded/${v}sram_bsim4_$s.sp --mode op --timeout 300
  $R op_uns_${v}sram_${s}_klu decks_op/unseeded/${v}sram_bsim4_$s.sp --mode op --opt klu --timeout 300
done; done
echo "### step counts: trap against gear (reference binary)"
$R st_rc_trap decks_misc/rc_pulse_edges.sp
$R st_rc_gear decks_misc/rc_pulse_edges.sp --opt method=gear
for m in trap gear; do
  $R st_prechain_free_$m decks/pre_chain_bsim4_1k.sp --opt method=$m --tran "2p 1n 0 1n"
  $R st_prelogic_free_$m decks/pre_logic_bsim4_1k.sp --opt method=$m --tran "2p 1n 0 1n"
  $R st_postchain_free_$m decks/chain_bsim4_1k.sp --opt klu --opt method=$m --tran "2p 1n 0 1n"
  $R st_postlogic_free_$m decks/logic_bsim4_1k.sp --opt klu --opt method=$m --tran "2p 1n 0 1n"
  $R st_prechain_cap_$m decks/pre_chain_bsim4_1k.sp --opt method=$m
done
echo "### bypass (instrumented binary)"
for f in chain ring logic sram; do
  $R by_pre_${f}_1k decks/pre_${f}_bsim4_1k.sp --bin $I --opt klu --opt bypass=1
  $R by_post_${f}_1k decks/${f}_bsim4_1k.sp --bin $I --opt klu --opt bypass=1
done
$R by_pre_chain_10k decks/pre_chain_bsim4_10k.sp --bin $I --opt klu --opt bypass=1
$R by_pre_sram_10k decks/pre_sram_bsim4_10k.sp --bin $I --opt klu --opt bypass=1
$R by_post_sram_10k decks/sram_bsim4_10k.sp --bin $I --opt klu --opt bypass=1 --tran "2p 200p"
$R i_post_sram_10k_klu_w200 decks/sram_bsim4_10k.sp --bin $I --opt klu --tran "2p 200p"
echo "### fixtures (reference binary, ASCII rawfiles)"
T="reltol=1e-6 abstol=1e-15 vntol=1e-9 chgtol=1e-17"
$R fx_rc decks_misc/rc_pulse_edges.sp --raw
$R fx_rc_tight decks_misc/rc_pulse_edges.sp --raw --opt "$T"
$R fx_prechain decks/pre_chain_bsim4_1k.sp --raw
$R fx_prechain_klu decks/pre_chain_bsim4_1k.sp --raw --opt klu
$R fx_prechain_gear decks/pre_chain_bsim4_1k.sp --raw --opt method=gear
$R fx_prechain_tight decks/pre_chain_bsim4_1k.sp --raw --opt "$T"
$R fx_postsram decks/sram_bsim4_1k.sp --raw --opt klu
$R fx_postsram_sp decks/sram_bsim4_1k.sp --raw
$R fx_postsram_tight decks/sram_bsim4_1k.sp --raw --opt klu --opt "$T"
echo "### small analog decks from the conformance corpus (instrumented binary; deck's own options and .tran)"
$R an_mosamp $C/tran/bench_ngspice_mosamp.sp --bin $I --raw
$R an_ota $C/regression/ota_buffer_large_step.sp --bin $I --raw
$R an_ota_klu $C/regression/ota_buffer_large_step.sp --bin $I --opt klu
$R an_latch_bjt $C/op/nodeset_latch.sp --mode op --print "v(q) v(qb)"
echo BATCH3_DONE
