#!/bin/sh
# 10k decks: pre and post layout, KLU then Sparse 1.3 (timeout 300 s each)
cd /home/claude/work/r4/oracle
I=/home/claude/work/r4/oracle/ng-instr/ngspice
for s in klu sp; do
for f in chain ring sram logic; do for v in pre post; do
  d=decks/${f}_bsim4_10k.sp; [ $v = pre ] && d=decks/pre_${f}_bsim4_10k.sp
  if [ $s = klu ]; then python3 -I scripts/run.py i_${v}_${f}_10k_klu $d --bin $I --opt klu --timeout 300
  else python3 -I scripts/run.py i_${v}_${f}_10k_sp $d --bin $I --timeout 300; fi
done; done; done
echo BATCH2_DONE
