#!/usr/bin/env python3
"""Writes the core's description of testbed cases and layouts to /home/claude/work/decks/<case>.txt, what ab.py and hw.py run.
Usage (inside `spice-env`): python3 research/audit/decks.py <case>... , `all` for the audit's set."""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "vs-ngspice"))
import fastest  # noqa: E402

DECKS = "/home/claude/work/decks"
SET = ["logic_1k", "ring_1k", "tran_chain_1k", "sram_1k", "sampler_1k", "mesh_600", "logic_10k", "tran_chain_10k", "ring_10k", "sram_10k",
       "tran_post_2k", "digital_pll", "digital_pll_use", "caravel_clocking", "caravel_clocking_use"]
os.makedirs(DECKS, exist_ok=True)
for name in (SET if sys.argv[1:] == ["all"] else sys.argv[1:]):
    case = fastest.Layout(name) if name in fastest.LAYOUTS else fastest.Circuit(name)
    with open(os.path.join(DECKS, name + ".txt"), "w") as file:
        file.write(case.core)
    print(name, case.transistors, "transistors,", len(case.nodes), "nodes")
