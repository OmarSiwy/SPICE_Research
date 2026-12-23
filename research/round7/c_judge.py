#!/usr/bin/env python3
"""Letter c's counts, for runners (build/remote.sh), in research/testbed:

    python3 ../round7/c_judge.py bend|oracle|rate|together|lazy|choose|one|certain|program|patches <case> ...

Cases: the testbed's, digital_pll_use (made by ../campaign/matrix/in_use_cases.sh), c_chip (c_chip.py) and the small decks of
../campaign/evaluations/own.py (UNSEEN), made here with stock ngspice's run alone. Added error is the distance from the converged
solution on the same grid; its limit here is ngspice's own distance, the stricter half of CAMPAIGN.md's rule.
"""
import json
import os
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(HERE, "..", "testbed"), os.path.join(HERE, "..", "campaign", "evaluations"), HERE]
import cases  # noqa: E402
import compare  # noqa: E402
import own  # noqa: E402
import c_chip  # noqa: E402

PROGRAM = os.path.join(cases.DATA, "build", "testbed")
A = ["share=1e-5", "relative=1", "incomplete=1e-3"]
HELD = "ce-publish,mx-incomplete"
SETTINGS = {
    "bend": [("ce-budget," + HELD, A), ("r7c-bend," + HELD, A), ("r7c-bend," + HELD, A + ["market=1"]), ("r7c-bend," + HELD, A + ["lead=0.5"])],
    "oracle": [("ce-budget,ce-publish,r7c-wildfire,r7c-screen", ["incomplete=1e-3", "gate=0", "floor=0", "weigh=0"]),
               ("ce-budget,ce-publish,r7c-wildfire,r7c-screen", ["incomplete=1e-3", "gate=.03", "down=.1", "verify=1"])],
    "together": [("ce-budget,ce-publish,r7c-rate,r7c-screen", ["incomplete=1e-3", "rate=0"]),
                 ("r7c-bend,ce-publish,r7c-rate,r7c-screen", ["incomplete=1e-3", "market=1", "rate=.1", "far=.3"])],
    "lazy": [("r7c-bend," + HELD, A + ["market=1"]), ("r7c-bend," + HELD, A + ["market=1", "lazy=1"])],
    "choose": [("ce-budget,ce-publish," + i, ["incomplete=1e-3", *o.split()]) for i, o in (("r7c-rate", "rate=0"), ("r7c-one", "eta=.1"), ("r7c-one", "eta=.03"), ("r7c-one", "eta=.01"), ("r7c-one", "eta=.03 keep=0"))],
    "one": [("ce-budget,ce-publish," + i, ["incomplete=1e-3", *o.split()]) for i, o in (("r7c-rate", "rate=0"), ("r7c-one", "eta=.01"), ("r7c-one", "eta=.01 far=.3"), ("r7c-one", "eta=.01 keep=0"), ("r7c-one", "eta=.01 keep=0 far=.3"))],
    "certain": [("ce-budget,ce-publish," + i, ["incomplete=1e-3", *o.split()]) for i, o in (("r7c-rate", "rate=0"), ("r7c-one", "eta=.01 keep=0 certain=1"), ("r7c-one", "eta=.01 keep=0 certain=1 far=.3"))],
    "program": [(i, ["factor=held", *o.split()]) for i, o in (("a-timed", ""), ("a-one", ""), ("a-one", "eta=.01"), ("a-one", "far=.3"), ("a-one", "eta=.01 far=.3"), ("a-one", "eta=.01 far=.3 certain=1"))],
    "patches": [("ce-budget,ce-publish,r7c-rate", ["incomplete=1e-3", *o.split()]) for o in ("rate=0", "rate=0 far=.3")],
    "rate": [("ce-budget,ce-publish,r7c-rate", ["incomplete=1e-3", *o.split()]) for o in ("rate=0", "rate=.1", "rate=.1 far=.3", "rate=0 far=.3")]}


def make(name):
    base = os.path.join(cases.DATA, "cases", name)
    if os.path.exists(base + ".ngspice"):
        return
    d = c_chip.chip() if name == "c_chip" else c_chip.chip(seed=5, side=5, counters=4, bits=8, gates=420) if name == "c_chip_2" else own.UNSEEN[name]() if name in own.UNSEEN else cases.describe(name)
    d.watch = list(d.nodes)
    open(base + ".txt", "w").write(d.core_text())
    with tempfile.TemporaryDirectory() as work:
        deck, files = cases.in_parts(d.ngspice_deck(os.path.join(work, "out")), os.path.join(work, "out"), d.nodes)
        compare.run_ngspice(compare.NGSPICE, deck, work, "deck")
        cases.write_table(base + ".ngspice", cases.read_parts(files))


def run(case, ideas, options):
    done = subprocess.run([PROGRAM, "tran", case, "ideas=" + ideas, "data=" + cases.DATA, "added=1", *options], capture_output=True, text=True)
    return json.loads(done.stdout) if done.returncode == 0 else done.stderr.strip()[-300:]


for case in sys.argv[2:]:
    make(case)
    truth = run(case, "", [])
    if isinstance(truth, str):
        print(case, "ngspice's loop:", truth, flush=True)
        continue
    print(f"{case} ngspice's loop: steps {truth['counts']['steps']} rejected {truth['counts']['rejected']} iterations {truth['counts']['iterations']} added {truth.get('added')}", flush=True)
    for ideas, options in SETTINGS[sys.argv[1]]:
        r = run(case, ideas, options)
        if isinstance(r, str):
            print(f"{case} {ideas} {' '.join(options)}: {r}", flush=True)
            continue
        c = r["counts"]
        same = all(c[k] == truth["counts"][k] for k in ("steps", "rejected"))
        share = max(r["added"][n] / truth["added"][n] for n in ("worst", "rms")) if "added" in r and "added" in truth else None
        print(f"{case} {ideas} {' '.join(options)}: grid {'kept' if same else 'MOVED'} iterations {c['iterations']} evaluations {c['evaluations']} solves {c['solves']} share {share} bits {r['answer']} added {r.get('added')} "
              + json.dumps({k: round(v, 4) for k, v in r["notes"].items()}), flush=True)
