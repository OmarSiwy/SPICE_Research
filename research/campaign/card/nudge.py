#!/usr/bin/env python3
"""How far ngspice's own total error moves when its longest step is nudged: the resolution of a comparison by the total.

    python3 ../campaign/card/nudge.py <case> [name=value ...]     in research/testbed
"""
import json, os, subprocess, sys
DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
base = None
for scale in (1, .98, .985, .99, .995, .998, 1.002, 1.005, 1.01, 1.015, 1.02):
    d = json.loads(subprocess.run([f"{DATA}/build/testbed", "tran", sys.argv[1], f"data={DATA}", f"longest_step_scale={scale}"] + sys.argv[2:], capture_output=True, text=True, check=True).stdout)
    base = base or d
    print(f"{sys.argv[1]} longest step x{scale:<6} steps {d['counts']['steps']} rejected {d['counts']['rejected']} iterations {d['counts']['iterations']} worst {d['error']['worst'] / base['error']['worst']:.3f} rms {d['error']['rms'] / base['error']['rms']:.3f} of ngspice's", flush=True)
