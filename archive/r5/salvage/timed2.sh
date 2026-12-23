#!/bin/sh
# confirmation batch: by-value slices, runs on/off, dense; one thread, under the lock
cd /home/claude/work/r5/salvage
for pass in 1 2; do for c in sram_1k logic_1k sampler_1k ring_1k sram_10k; do
 r=20; [ $c = sram_10k ] && r=4
 echo "== $c pass $pass cc-factor"; timeout 60 bin/race-lu data/$c.bin repeats=$r
 echo "== $c pass $pass lab runs on"; timeout 60 bin/race-lu-lab2 data/$c.bin repeats=$r
 echo "== $c pass $pass lab runs off"; timeout 60 bin/race-lu-lab2 data/$c.bin repeats=$r runs=off
done; done
echo "== dense"; timeout 60 bin/race-dense
