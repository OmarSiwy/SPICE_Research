#!/usr/bin/env python3
"""One line a run: one.py <case>[,case] [ideas] [name=value ...]; TESTBED_DATA as in own.py."""
import json
import os
import subprocess
import sys

DATA = os.environ["TESTBED_DATA"]
for case in sys.argv[1].split(","):
    ideas = [a for a in sys.argv[2:] if "=" not in a]
    done = subprocess.run([f"{DATA}/build/testbed", "tran", case, "ideas=" + ",".join(ideas), "data=" + DATA] + [a for a in sys.argv[2:] if "=" in a], capture_output=True, text=True)
    if done.returncode:
        print(case, done.stderr.strip())
        continue
    d = json.loads(done.stdout)
    c = d["counts"]
    print(f"{case:18s} evals {c['evaluations']} iters {c['iterations']} rounds {c['rounds']} steps {c['steps']} rej {c['rejected']} pairs/factor {c['factor_pairs'] / max(1, c['factors']):.0f} "
          f"factors {c['factors']} solve {c['solve_entries'] / max(1, c['solves']):.0f} worst {d['error']['worst']:.5g} rms {d['error']['rms']:.5g} s {d['seconds']:.1f}",
          {k: float(f"{v:.4g}") for k, v in d["notes"].items()}, flush=True)
