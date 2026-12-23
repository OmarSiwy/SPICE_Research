#!/bin/sh
cd /home/claude/work/r4/bigdesigns
while pgrep -f "python3 -I (pdn4|run_design|n3m|mats|diag_n3).py" > /dev/null; do sleep 5; done
rm -f out_*_n3x.json logs/n3x_*
for d in gpio_control_block digital_pll caravel_clocking mgmt_protect; do python3 -I n3x.py $d draws=0,3,5,6 > logs/n3x_$d.log 2>&1; done
for d in housekeeping RAM128; do python3 -I n3x.py $d draws=0,3,5,6 > logs/n3x_$d.log 2>&1; done
python3 -I n3x.py RAM256 draws=0,3 > logs/n3x_RAM256.log 2>&1; python3 -I n3x.py RAM256 draws=5,6 >> logs/n3x_RAM256.log 2>&1
for d in caravel_core mgmt_core_wrapper; do for dr in 0 3 5; do python3 -I n3x.py $d draws=$dr >> logs/n3x_$d.log 2>&1; done; done
echo N3XDONE >> logs/n3x_done.flag
[ -f ext/srampg/sandwich_trans/sandwich_trans.sp ] || (cd ext/srampg/sandwich_trans && tar -xjf sandwich_trans.sp.tar.bz2 --no-same-owner)
f=$(ls ext/srampg/sandwich_trans/*.sp 2>/dev/null | head -1); [ -n "$f" ] && python3 -I pdn4.py "$f" countsonly nond > logs/pdn_sandwich.log 2>&1
for d in housekeeping RAM256 caravel_core; do for a in 2e12 2e9; do python3 -I run_design.py $d kry alpha=$a draws=0 n2cap=6e9 b1cap=0 >> logs/kry_alpha_$d.log 2>&1; done; done
echo FINALDONE >> logs/final_done.flag
