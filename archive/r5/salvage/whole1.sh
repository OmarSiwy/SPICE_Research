#!/bin/sh
cd /home/claude/work/r5/salvage; E=$PWD/out/bin/espice
timeout 200 python3 -I whole.py $E runs=7 op_chain_100 dc_sweep_64 ac_cs_1001 ac_amp_100 tran_chain_100 tran_post_200 op_chain_1k ring_100 logic_100 sram_100 sampler_100
timeout 380 python3 -I whole.py $E runs=3 dc_sweep_1024 op_mesh_1k op_chain_10k tran_chain_1k ring_1k sampler_1k sram_1k logic_1k tran_post_2k
