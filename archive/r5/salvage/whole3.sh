#!/bin/sh
cd /home/claude/work/r5/salvage; E=$PWD/out/bin/espice
timeout 60 python3 -I whole.py $E runs=5 sram_100 sampler_100
timeout 200 python3 -I whole.py $E runs=3 sampler_1k sram_1k logic_1k tran_post_2k
