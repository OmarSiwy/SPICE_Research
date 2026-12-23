#!/bin/bash
# Region split of the 13 cases, 1 worker, 3 processes each.
A=/home/claude/work/r5/audit-linear; D=$A/bin/native-probe/bin/vs-driver; mkdir -p $A/logs/shares
for c in op_chain_100 op_chain_1k op_chain_10k tran_chain_100 tran_chain_1k tran_chain_10k tran_post_200 tran_post_2k dc_sweep_64 dc_sweep_1024 ac_cs_1001 ac_amp_100 op_mesh_1k; do
 for r in 1 2 3; do $D $A/cases/$c.txt $A/logs/shares/$c.$r.out workers=1 repeats=1 "$@"; done; done
