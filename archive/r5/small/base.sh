#!/bin/sh
# Baseline on this machine: the parity branch's probe driver and ngspice (serial build), 5 runs each.
P=/home/claude/work/cc-parity/research/vs-ngspice/zig-out/release-probe/bin/vs-driver
B=/home/claude/work/parity-baseline/release-probe/bin/vs-driver
N=/home/claude/work/r4/oracle/ng/bin/ngspice
cd /home/claude/work/r5/small
for c in op_chain_100 tran_chain_100 tran_post_200 dc_sweep_64 dc_sweep_1024; do
 for r in 1 2 3 4 5; do
  $P cases/$c.txt out/$c.parity.$r workers=1 repeats=1
  $B cases/$c.txt out/$c.base.$r workers=1 repeats=1
  $N -b cases/$c.cir > out/$c.ng.$r.log 2>&1
 done
done
