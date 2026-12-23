#!/bin/sh
# Krylov stage for every design, one process at a time. Small designs: all seven draws, all three preconditioners.
cd /home/claude/work/r4/bigdesigns
for d in spare_logic_block gpio_control_block caravel_clocking digital_pll mgmt_protect; do python3 -I run_design.py $d kry draws=0,1,2,3,4,5,6 n2cap=6e9 b1cap=4e9 > logs/kry_$d.log 2>&1; done
for dr in 0,1,2 3,4 5,6; do python3 -I run_design.py housekeeping kry draws=$dr n2cap=6e9 b1cap=4e9 >> logs/kry_housekeeping.log 2>&1; done
python3 -I run_design.py RAM128 kry draws=0,1,2,3,4,5,6 n2cap=6e9 b1cap=4e9 > logs/kry_RAM128.log 2>&1
for dr in 0,1 2,3 4,5 6; do python3 -I run_design.py RAM256 kry draws=$dr n2cap=6e9 b1cap=4e9 >> logs/kry_RAM256.log 2>&1; done
for d in caravel_core mgmt_core_wrapper; do
  for dr in 0 1 2 3 5; do python3 -I run_design.py $d kry draws=$dr n2cap=6e9 b1cap=0 >> logs/kry_$d.log 2>&1; done
  python3 -I run_design.py $d kry draws=4,6 n2cap=0 b1cap=0 >> logs/kry_$d.log 2>&1
done
echo ALLDONE >> logs/kry_done.flag
