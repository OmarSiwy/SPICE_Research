#!/bin/sh
cd /home/claude/work/r4/bigdesigns
while [ ! -f logs/rest_done.flag ]; do sleep 15; done
for d in spare_logic_block gpio_control_block caravel_clocking digital_pll mgmt_protect; do python3 -I n3m.py $d draws=0,1,2,3,4,5,6 theta=1,0.3 > logs/n3m_$d.log 2>&1; done
for d in housekeeping RAM128; do python3 -I n3m.py $d draws=0,3,5,6 theta=1,0.3 > logs/n3m_$d.log 2>&1; python3 -I n3m.py $d draws=1,2,4 >> logs/n3m_$d.log 2>&1; done
python3 -I n3m.py RAM256 draws=0,3 theta=1,0.3 > logs/n3m_RAM256.log 2>&1; python3 -I n3m.py RAM256 draws=6 theta=1,0.3 >> logs/n3m_RAM256.log 2>&1; python3 -I n3m.py RAM256 draws=1,2,4,5 >> logs/n3m_RAM256.log 2>&1
for d in caravel_core mgmt_core_wrapper; do python3 -I n3m.py $d draws=0 theta=1,0.3 > logs/n3m_$d.log 2>&1; python3 -I n3m.py $d draws=3 theta=1 >> logs/n3m_$d.log 2>&1; python3 -I n3m.py $d draws=1,2,4,5,6 >> logs/n3m_$d.log 2>&1; done
echo N3MDONE >> logs/n3m_done.flag
