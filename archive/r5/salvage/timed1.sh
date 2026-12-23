#!/bin/bash
# One hold of the lock: every kernel race, base and lab builds alternated.
cd /home/claude/work/r5/salvage; R=../solver/data; mkdir -p logs; date; cat /proc/loadavg
for r in 1 2; do for b in race-lu race-lu-lab; do echo "== $b round $r"
 timeout 60 bin/$b $R/op_chain_100.bin $R/dc_sweep_64.bin $R/tran_post_200.bin repeats=600
 timeout 60 bin/$b data/sram_1k.bin data/logic_1k.bin data/ring_1k.bin data/sampler_1k.bin repeats=80
 timeout 60 bin/$b data/tran_post_2k.bin data/sram_10k.bin data/logic_10k.bin repeats=12
 [ $r = 1 ] && timeout 60 bin/$b $R/op_mesh_1k.bin repeats=12 seq=true; done; done
for r in 1 2; do echo "== fresh round $r"; timeout 90 bin/race-lu2 data/sram_1k.bin data/logic_1k.bin data/sram_10k.bin data/logic_10k.bin $R/op_mesh_1k.bin repeats=24
 for b in race-lu2 race-lu2-lab; do for o in x=1 align=64; do echo "== $b $o round $r"; timeout 60 bin/$b $R/ac_amp_100.bin data/ac_amp_1k.bin repeats=120 $o; done; done; done
echo "== pool"; timeout 60 bin/race-pool; timeout 60 bin/race-pool
cat /proc/loadavg; date
