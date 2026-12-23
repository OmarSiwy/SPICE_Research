#!/bin/sh
# remainder of the 10k matrix, started after batch2.sh was stopped (its running child is left to finish)
cd /home/claude/work/r4/oracle
I=/home/claude/work/r4/oracle/ng-instr/ngspice
while pgrep -f "ng-instr/ngspice -b" > /dev/null; do sleep 2; done
R="python3 -I scripts/run.py"
$R i_pre_logic_10k_klu decks/pre_logic_bsim4_10k.sp --bin $I --opt klu --timeout 300
$R i_post_logic_10k_klu decks/logic_bsim4_10k.sp --bin $I --opt klu --timeout 330
for f in chain ring sram logic; do $R i_pre_${f}_10k_sp decks/pre_${f}_bsim4_10k.sp --bin $I --timeout 300; done
# short-window runs so that Sparse 1.3 on thick decks finishes: both solvers on the same window
for f in sram logic; do
  $R i_post_${f}_10k_klu_w60 decks/${f}_bsim4_10k.sp --bin $I --opt klu --tran "2p 60p" --timeout 300
  $R i_post_${f}_10k_sp_w60 decks/${f}_bsim4_10k.sp --bin $I --tran "2p 60p" --timeout 330
done
for f in chain ring; do $R i_post_${f}_10k_sp decks/${f}_bsim4_10k.sp --bin $I --timeout 330; done
echo BATCH2B_DONE
