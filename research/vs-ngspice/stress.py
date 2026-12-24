#!/usr/bin/env python3
"""One BSIM4 transistor under stress, in the core and in ngspice builds: the deck that shows release 47's fault (DECISIONS SC13).

    python3 stress.py <vs-driver> <ngspice>...        drain current at Vds 1.0, Vgs 0.8 V, microamperes, a column a program

`ku0` and `kvth0` make mobility and threshold answer the distances `sa` and `sb` to the edge of the active area.
"""
import os
import re
import subprocess
import sys
import tempfile

import fastest

STRESS = "ku0=-4e-6 kvth0=2e-8 saref=2.7e-7 sbref=2.7e-7"
card = next(line for line in fastest.Circuit("ring_100").core.split("\n") if line.startswith("card nch ")).split(" parameters ")[1]
driver, *builds = sys.argv[1:]
with tempfile.TemporaryDirectory() as work:
    deck, answers = os.path.join(work, "deck"), os.path.join(work, "answers")
    for more, place in (("", ""), (STRESS, ""), (STRESS, "sa=1.5e-7 sb=1.5e-7"), (STRESS, "sa=3e-7 sb=1.5e-7")):
        parameters = f"{card} {more}".strip()
        open(deck, "w").write(f"node d\nnode g\ncard n bsim4va 1 geometry w=4e-7 l=1e-7 {place} parameters {parameters}\nvdc d 0 1.0\nvdc g 0 0.8\nm n d g 0 0\nop\nwatch d\n")
        subprocess.run([driver, deck, answers, "workers=1", "repeats=1"], check=True, capture_output=True)
        currents = [1e6 * abs(fastest.c.parse_core(open(answers).read())["rows"][0][-2])]    # the sources' currents come last
        level = parameters.replace("type=1.0 ", "")
        for program in builds:
            open(deck, "w").write(f"* stress\n.model n nmos level=54 version=4.8 {level}\nvd d 0 1.0\nvg g 0 0.8\nm1 d g 0 0 n w=4e-7 l=1e-7 {place}\n.op\n.control\nset numdgt=8\nop\nprint 1e6*i(vd)\n.endc\n.end\n")
            said = subprocess.run([program, "-b", deck], capture_output=True, text=True).stdout
            currents.append(abs(float(re.search(r"i\(vd\) = (\S+)", said)[1])))
        print(f"{'ku0 ' if more else 'the card as it is '}{place:24}" + "  ".join(f"{i:.5f}" for i in currents))
