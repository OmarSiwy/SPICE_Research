#!/bin/bash
# kept against fresh memory, alone on the machine; the 10,000-transistor cases take fewer turns
W=/home/claude/work/window-scratch; cd /home/claude/work/cc-window
t() { cat /proc/loadavg; python3 -B research/window/memory.py times $W/wmem/zig-out/release/bin/window-memory $W/decks "$@"; cat /proc/loadavg; }
t turns=41 ring_100 logic_100 sram_100 sampler_100
t turns=21 ring_1k logic_1k sram_1k sampler_1k
t turns=5 tran_chain_10k logic_10k sram_10k ring_10k
