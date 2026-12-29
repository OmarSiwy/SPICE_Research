#!/usr/bin/env python3
"""What a transient is made of, by region, on many kinds of circuit: one run a circuit of a driver built with -Dprobe.
    regions.py <driver> <answers.tsv> <workers> <deck.txt>...
A row a circuit: transistors, unknowns, accepted, rejected, iterations, evaluations, directions of the held solve, then the milliseconds of each region."""
import os
import subprocess
import sys

REGIONS = ("evaluate", "assemble", "factor", "solve", "converge", "step_control", "stamp_linear", "events", "commit_snapshot", "output", "symbolic", "schedule", "plan")
driver, into, workers = sys.argv[1:4]
done = set()
if os.path.exists(into):
    done = {line.split("\t")[0] for line in open(into)}
with open(into, "a") as out:
    if not done:
        print("circuit", "transistors", "unknowns", "accepted", "rejected", "iterations", "evaluations", "directions", "linear", "bypass", *REGIONS, "run", sep="\t", file=out)
    for deck in sys.argv[4:]:
        name = os.path.basename(deck).removesuffix(".txt").removesuffix(".tran")
        if name in done:
            continue
        done.add(name)
        answers = f"{into}.{os.getpid()}.out"
        try:
            ran = subprocess.run([driver, deck, answers, f"workers={workers}", "repeats=1"], capture_output=True, timeout=300)
        except subprocess.TimeoutExpired:
            print(name, "over 300 s", sep="\t", file=out, flush=True)
            continue
        if ran.returncode:
            print(name, "refused", sep="\t", file=out, flush=True)
            continue
        at = dict.fromkeys(REGIONS, 0.0)
        status = ""
        found = dict(transistors=0, unknowns=0, accepted=0, rejected=0, iterations=0, evaluations=0, directions=0, linear="", bypass="", run=0)
        for line in open(answers, errors="replace"):
            w = line.split()
            if not w:
                continue
            if w[0] == "row":
                break
            if w[0] == "status":
                status = w[1]
            elif w[0] == "unknowns" and w[1].isdigit():
                found["unknowns"] = int(w[1])
            elif w[0] == "run_ns":
                found["run"] = int(w[1]) / 1e6
            elif w[0] == "steps":
                found["accepted"], found["rejected"], found["iterations"] = int(w[2]), int(w[4]), int(w[6])
            elif w[0] == "krylov":
                found["directions"] = int(w[2].split("=")[1])
            elif w[0] == "evaluation" and len(w) > 3 and w[3].isdigit():
                found["transistors"] += int(w[3])
            elif w[0] in ("linear", "bypass"):
                found[w[0]] = w[1]
            elif w[0] == "region" and w[1] in at:
                at[w[1]] = int(w[4]) / 1e6
                if w[1] == "evaluate":
                    found["evaluations"] = int(w[3])
        os.remove(answers)
        if status != "complete":  # the driver ends with 0 all the same
            print(name, status, sep="\t", file=out, flush=True)
            continue
        print(name, *(found[k] for k in ("transistors", "unknowns", "accepted", "rejected", "iterations", "evaluations", "directions", "linear", "bypass")), *(f"{at[r]:.2f}" for r in REGIONS), f"{found['run']:.2f}", sep="\t", file=out, flush=True)
