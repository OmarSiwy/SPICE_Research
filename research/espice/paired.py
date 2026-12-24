#!/usr/bin/env python3
"""The error of one vs-driver under two sets of pins, at the same moved tolerances (reltol and vntol by up to 0.2%), pair by pair, so that
the path of the steps falls out: b's worst and rms error less a's, in % of ngspice's own, against the case's fine table.
Usage: spice-env python3 research/espice/paired.py <driver> <pins a> <pins b> [pairs=40] <case>...   (pins by comma, `-` for none)"""
import os
import statistics
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "vs-ngspice"))
import fastest  # noqa: E402

pairs = next((int(w[6:]) for w in sys.argv if w.startswith("pairs=")), 40)
driver, a, b, *cases = [w for w in sys.argv[1:] if not w.startswith("pairs=")]
pins = [[w for w in text.split(",") if w != "-"] for text in (a, b)]
with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
    for name in cases:
        circuit = fastest.Layout(name) if name in fastest.LAYOUTS else fastest.Circuit(name)
        deck, answers = os.path.join(work, "deck"), os.path.join(work, "answers")
        open(deck, "w").write(circuit.core)
        own = fastest.errors(circuit, fastest.seconds_of_ngspice(circuit, ("", "", "ng", "KLU", 0, 1), [0], work)[1]["rows"])
        found, alike = ([], []), 0
        for k in range(pairs):
            scale = 1 + 0.002 * (2 * k / max(pairs - 1, 1) - 1)
            steps = []
            for which, words in enumerate(pins):
                subprocess.run([driver, deck, answers, "workers=1", "repeats=1", f"accuracy.reltol={1e-3 * scale!r}", f"accuracy.vntol={1e-6 * scale!r}", *words], check=True, capture_output=True)
                out = fastest.c.parse_core(open(answers).read())
                found[which].append(fastest.errors(circuit, out["rows"]))
                steps.append(len(out["rows"]))
            alike += steps[0] == steps[1]
        for i, what in ((1, "rms"), (0, "worst")):
            d = [100 * (y[i] - x[i]) / own[i] for x, y in zip(*found)]
            print(f"{name} {what:5} ngspice {1e3 * own[i]:.3f} mV, a {100 * statistics.mean(x[i] for x in found[0]) / own[i]:.1f}% of it; b less a {statistics.mean(d):+.3f}% +- "
                  f"{statistics.stdev(d) / len(d) ** 0.5:.3f}, largest {max(map(abs, d)):.2f}; same number of rows in {alike} of {pairs}", flush=True)
