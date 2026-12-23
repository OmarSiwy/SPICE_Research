#!/usr/bin/env python3
"""Writes the 13 cases' core descriptions (research/vs-ngspice/compare.py's own)
and the audit's larger ones into cases/."""
import os, sys
sys.path.insert(0, "/home/claude/work/cc-audit/research/vs-ngspice")
sys.dont_write_bytecode = True
import compare as c
out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "cases")
made = dict(c.CASES)
made["post_20k"] = lambda: c.chain(10000, False, segments=10)
made["mesh_4k"] = lambda: c.grid(48, 48, 4)
made["amp_1k"] = lambda: c.with_analysis(c.inverting_chain(500), ("ac", "vin", 200, 1e6, 1e11))
made["amp_20"] = lambda: c.with_analysis(c.inverting_chain(10), ("ac", "vin", 200, 1e6, 1e11))
made["amp_50"] = lambda: c.with_analysis(c.inverting_chain(25), ("ac", "vin", 200, 1e6, 1e11))
made["pulse_20"] = lambda: c.with_analysis(c.chain(10, True, segments=3), ("tran", 10e-12, 2e-9))
made["pulse_100"] = lambda: c.with_analysis(c.chain(50, True, segments=3), ("tran", 10e-12, 2e-9))
for name, build in made.items():
    open(os.path.join(out, name + ".txt"), "w").write(build().core_text())
    print(name, build().size())
