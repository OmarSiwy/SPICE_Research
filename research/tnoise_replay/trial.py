#!/usr/bin/env python3
"""Whether a transient run with replay may be read by `tnoise` (docs/DECISIONS.md TN1, Features.replay_bar).

    trial.py run     every (circuit, node, instant) three ways, into $OUT/answers.tsv; resumed where it stopped
    trial.py judge   the line below, each clause with its number
    trial.py plans   clause 4 over again, from the transient's own plan (see RESULT)

`tnoise` is linear about the published points. Replay publishes points that are off by its budget, so its noise is off by
what those points move it. Three runs an instant, all by the timing driver: the run as the planner has it now (every
transistor evaluated), the same with `bypass=budget` pinned, and a refined one (steps of at most 1 ps, reltol 1e-6, tnoise's
own steps landing on every point of it). sigma is `onoise_sigma` at the end of a run that ends at the instant.

THE LINE, committed before the first run. With x = |sigma/sigma_refined - 1|:
  0. the refined run stands for the truth: on logic_1k, steps of at most 0.5 ps and reltol 1e-7 move its sigma by less than
     a tenth of the worst x of the evaluated run;
  1. the worst x with replay is at most 1.25 times the worst x of the evaluated run;
  2. the median x with replay is at most 1.25 times that of the evaluated run;
  3. no instant has x above 0.02 with replay where the evaluated run has it below 0.01;
  4. replay did run: the plan says `bypass budget` for every row of its column.
All five: the bar goes. Any miss: it stays, with the number.

RESULT (written after). 0 to 3 hold; 4 fails as `judge` reads it, for it reads the wrong plan: the driver prints the plan
of the session's query, which is `tnoise`, and that has no transistor to replay. `plans` runs the same decks with the same
pin and asks the transient alone, whose plan the driver does print.
"""
import os
import statistics
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path[:0] = [os.path.join(HERE, "..", "vs-ngspice")]
import compare  # noqa: E402

DRIVER = os.environ.get("DRIVER", "/home/omare/Documents/Projects/Ongoing/spice-work/claude/work/bin/coverage/bin/vs-driver")
OUT = os.environ.get("OUT", "/home/omare/Documents/Projects/Ongoing/spice-work/coverage/tnoise")
# Outputs of gates that switch, an amplifying node and a node behind a pass gate; instants on edges and between them.
NODES = {"logic_1k": ("g2_7", "g6_12", "g11_24"), "sram_1k": ("bl0", "blb0", "q0_0"), "sampler_1k": None, "ring_1k": None}
INSTANTS = (0.6e-9, 0.73e-9, 1.0e-9, 1.31e-9)
WAYS = {"evaluated": (0, ["bypass=none"]), "replay": (0, ["bypass=budget"]), "refined": (1e-12, ["bypass=none", "accuracy.reltol=1e-6"]), "finer": (5e-13, ["bypass=none", "accuracy.reltol=1e-7"])}
ANSWERS = os.path.join(OUT, "answers.tsv")


def nodes(name, d):
    moving = [n for n in d.nodes if not n.startswith(("v", "p"))]
    return [n for n in NODES[name] or () if n in d.known] or [moving[k * len(moving) // 4] for k in (1, 2, 3)]


def known():
    return {tuple(line.split("\t")[:4]): line.rstrip("\n").split("\t")[4:] for line in open(ANSWERS)} if os.path.exists(ANSWERS) else {}


def run():
    os.makedirs(OUT, exist_ok=True)
    done = known()
    for name in NODES:
        for way, (cap, pins) in WAYS.items():
            if way == "finer" and name != "logic_1k":
                continue
            for instant in INSTANTS:
                d = compare.CASES[name]()
                d.analysis = ("tran", 10e-12, instant)
                for node in nodes(name, d):
                    if (name, node, f"{instant:g}", way) in done:
                        continue
                    text, answers = os.path.join(OUT, "deck.txt"), os.path.join(OUT, "deck.out")
                    with open(text, "w") as file:
                        file.write(d.core_text(cap))
                    said = subprocess.run([DRIVER, text, answers, "workers=8", "repeats=1", f"noise={node}", *pins], capture_output=True, text=True)
                    lines = open(answers).read().splitlines() if said.returncode == 0 else []
                    row = next((line.split() for line in lines if line.startswith("row ")), None)
                    bypass = next((line.split()[1] for line in lines if line.startswith("bypass ")), "none")
                    with open(ANSWERS, "a") as file:
                        file.write("\t".join((name, node, f"{instant:g}", way, row[2] if row else "failed: " + said.stderr.strip()[:80], bypass)) + "\n")
                    print(name, node, instant, way, row and row[2], bypass, flush=True)


def judge():
    done = known()
    keys = sorted({key[:3] for key in done})
    off = lambda key, way, truth="refined": abs(float(done[(*key, way)][0]) / float(done[(*key, truth)][0]) - 1)
    exact, replay = [off(key, "evaluated") for key in keys], [off(key, "replay") for key in keys]
    truth = max(off(key, "refined", "finer") for key in keys if key[0] == "logic_1k")
    for key, a, b in zip(keys, exact, replay):
        print(*key, done[(*key, "refined")][0], f"evaluated {a:.2e} replay {b:.2e}", sep="\t")
    print(f"0. the refined run is within {truth:.2e}, a tenth of the worst is {max(exact) / 10:.2e}: {truth < max(exact) / 10}")
    print(f"1. worst {max(replay):.2e} against {max(exact):.2e}, {max(replay) / max(exact):.2f} times: {max(replay) <= 1.25 * max(exact)}")
    print(f"2. median {statistics.median(replay):.2e} against {statistics.median(exact):.2e}, {statistics.median(replay) / statistics.median(exact):.2f} times: {statistics.median(replay) <= 1.25 * statistics.median(exact)}")
    bad = [key for key, a, b in zip(keys, exact, replay) if b > 0.02 and a < 0.01]
    print(f"3. {len(bad)} of {len(keys)} instants above 0.02 where the evaluated run is under 0.01 {bad}: {not bad}")
    ran = {done[(*key, "replay")][1] for key in keys}
    print(f"4. bypass {ran}: {ran == {'budget'}}")


def plans():
    done, said = known(), set()
    for name in NODES:
        for instant in INSTANTS:
            d = compare.CASES[name]()
            d.analysis = ("tran", 10e-12, instant)
            text, answers = os.path.join(OUT, "plan.txt"), os.path.join(OUT, "plan.out")
            with open(text, "w") as file:
                file.write(d.core_text())
            subprocess.run([DRIVER, text, answers, "workers=8", "repeats=1", "bypass=budget"], check=True, capture_output=True)
            said.add(next(line.split()[1] for line in open(answers) if line.startswith("bypass ")))
    keys = sorted({key[:3] for key in done})
    apart = [abs(float(done[(*key, "replay")][0]) / float(done[(*key, "evaluated")][0]) - 1) for key in keys]
    print(f"4. the transients' plans say {said}: {said == {'budget'}}; sigma differs from the evaluated run's at {sum(v > 0 for v in apart)} of {len(keys)}, by {statistics.median(apart):.1e} in the middle and {max(apart):.1e} at most")


if __name__ == "__main__":
    {"run": run, "judge": judge, "plans": plans}[sys.argv[1]]()
