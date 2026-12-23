#!/bin/sh
# Runs after the Krylov stage: public matrices, SRAM-PG power grids, step-size points on the larger designs.
cd /home/claude/work/r4/bigdesigns
while [ ! -f logs/kry_done.flag ]; do sleep 15; done
R3=/home/claude/work/r3/netlists/ext
python3 -I mats.py $R3/GLU_public/src/nicslu/demo/ASIC_100k.mtx $R3/GLU_public/src/add32.mtx $R3/nicslu/nicslu202110/demo/add20.mtx ext/SS/ParU/Matrix/rajat01.mtx ext/SS/ParU/Matrix/rajat19.mtx ext/SS/ParU/Matrix/adder_dcop_05.mtx ext/TRI/packages/shylu/shylu_node/basker/test/matrix1.mtx ext/TRI/packages/ifpack2/test/belos/AdditiveSchwarzAmesos2/opamp_mtx1.mm ext/TRI/packages/ifpack2/test/belos/AdditiveSchwarzAmesos2/opamp_mtx2.mm ext/XR/Netlists/Certification_Tests/XyceAsLibrary/hb_matrix1.mm > logs/mats.log 2>&1
python3 -I pdn4.py ext/srampg/ssram_trans/ssram_trans.sp > logs/pdn_ssram.log 2>&1
for d in housekeeping RAM256 caravel_core mgmt_core_wrapper; do for a in 2e12 2e9; do python3 -I run_design.py $d kry alpha=$a draws=0 n2cap=6e9 b1cap=0 >> logs/kry_alpha_$d.log 2>&1; done; done
(cd ext/srampg/sandwich_trans && tar -xjf sandwich_trans.sp.tar.bz2 --no-same-owner && ls -la > ../../../logs/sandwich_ls.log 2>&1)
echo RESTDONE >> logs/rest_done.flag
