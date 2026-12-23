#!/bin/bash
cd /home/claude/work/window-scratch
for c in tran_chain_10k logic_10k sram_10k ring_10k; do ./mainprobe/zig-out/release/bin/vs-driver decks/$c.txt /tmp/prof.out workers=1 repeats=1 window=1; echo "== $c"; grep -E "^(run_ns|steps|region (evaluate|assemble|factor|solve|converge|step_control|stamp_linear|symbolic|commit|output))" /tmp/prof.out; done
