#!/bin/sh
cd /home/claude/work/r4/bigdesigns
while pgrep -f "bigdesigns/pdn4.py|python3 -I pdn4.py" > /dev/null; do sleep 5; done
R3=/home/claude/work/r3/netlists/ext
python3 -I mats.py $R3/GLU_public/src/add32.mtx $R3/nicslu/nicslu202110/demo/add20.mtx ext/SS/ParU/Matrix/rajat01.mtx ext/SS/ParU/Matrix/rajat19.mtx ext/SS/ParU/Matrix/adder_dcop_05.mtx ext/TRI/packages/shylu/shylu_node/basker/test/matrix1.mtx ext/TRI/packages/ifpack2/test/belos/AdditiveSchwarzAmesos2/opamp_mtx1.mm ext/TRI/packages/ifpack2/test/belos/AdditiveSchwarzAmesos2/opamp_mtx2.mm ext/XR/Netlists/Certification_Tests/XyceAsLibrary/hb_matrix1.mm > logs/mats2.log 2>&1
for d in housekeeping RAM256 caravel_core; do python3 -I diag_n3.py $d 0 >> logs/diag_n3.log 2>&1; done
(cd ext/srampg/sandwich_trans && tar -xjf sandwich_trans.sp.tar.bz2 --no-same-owner && ls -la > ../../../logs/sandwich_ls.log 2>&1)
echo RESTDONE >> logs/rest_done.flag
while [ ! -f logs/n3m_done.flag ]; do sleep 15; done
python3 -I run_design.py caravel_core kry draws=0 m=150 n2cap=0 b1cap=0 tag=_m150 > logs/kry_caravel_core_m150.log 2>&1
for d in housekeeping RAM256 caravel_core; do for a in 2e12 2e9; do python3 -I run_design.py $d kry alpha=$a draws=0 n2cap=6e9 b1cap=0 >> logs/kry_alpha_$d.log 2>&1; done; done
f=$(ls ext/srampg/sandwich_trans/*.sp 2>/dev/null | head -1); [ -n "$f" ] && python3 -I pdn4.py "$f" countsonly nond > logs/pdn_sandwich.log 2>&1
echo FINALDONE >> logs/final_done.flag
