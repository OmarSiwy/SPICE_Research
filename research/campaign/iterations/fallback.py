#!/usr/bin/env python3
"""The relaxation's way out, forced: a step that does not settle (most_sweeps=3) and a block without an answer (break_at=20).
Each must hand over from the last settled step, keep the added error within the class (ngspice's own, or 1% of its total error) and
give equal bits twice. The loop that takes over publishes the updated point (ce-publish): without it ring_100 and opamp_open end at 1.09
and 1.11 of ngspice's own added error. The total error is shown, not judged: the grid is ngspice's."""
import json, os, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import own  # noqa: E402
DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
PROGRAM = os.environ.get("PROGRAM", os.path.join(DATA, "build", "testbed"))
def run(case, *o): return json.loads(subprocess.run([PROGRAM, "tran", case, f"data={DATA}", *o], capture_output=True, text=True, check=True).stdout)
bad = 0
own.need(["latch_trip"])                                    # a case of this batch
for case in "latch_trip ring_100 sampler_100 sram_100 opamp_open logic_100".split():
    plain = run(case, "added=1")
    for how in (["most_sweeps=3", "merge=1"], ["break_at=20"]):
        a, b = (run(case, "ideas=ci-relax,ce-publish", "settle=0.01", "still=0.001", "enough=1", "budget=1", "added=1", *how) for _ in range(2))
        at = a["notes"].get("whole_at_step")
        good = a["answer"] == b["answer"] and at is not None and a["added"]["worst"] <= max(plain["added"]["worst"], .01 * plain["error"]["worst"])
        bad += not good
        print(f"{case:12s} {' '.join(how):22s} from step {at}, {a['counts']['steps']} steps (ngspice {plain['counts']['steps']}), added {a['added']['worst']:.3g} (ngspice {plain['added']['worst']:.3g}), total {a['error']['worst'] / plain['error']['worst']:.4f} of ngspice's, bits {'equal' if a['answer'] == b['answer'] else 'DIFFER'}{'' if good else '  FAILED'}")
sys.exit(bad > 0)
