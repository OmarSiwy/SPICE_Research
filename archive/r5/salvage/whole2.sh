#!/bin/sh
cd /home/claude/work/r5/salvage; E=$PWD/out/bin/espice
for c in tran_post_2k tran_chain_10k sram_10k ring_10k sampler_10k logic_10k; do grep -q "\"case\": \"$c\"" logs/whole.json || timeout 280 python3 -I whole.py $E runs=1 $c || echo "$c stopped"; done
