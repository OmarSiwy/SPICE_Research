cd /home/claude/work/r5/window
for c in sram_10k ring_10k logic_10k; do for w in 1 4 8 16 32; do timeout 500 ./win2 $c W=$w replay=1e-6 log=log/$c.$w > log/$c.$w.txt; cut -d'|' -f1,2,3 log/$c.$w.txt; done; done
