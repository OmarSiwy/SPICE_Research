#!/usr/bin/env python3
"""A third-order step without Newton (c-ros3p, research/testbed) at the error of today's default run, priced by today's instructions (README.md, the third line).

    python3 third.py run <out.jsonl>        counts of both sides on the testbed; needs its built program and LD_LIBRARY_PATH to its transistor
    python3 third.py judge <out.jsonl>
"""
import collections
import json
import math
import multiprocessing
import os
import subprocess
import sys

import front
import shares

DATA = front.P + "claude/work/testbed-data-47"
LARGE = "logic_1k logic_1k_t50 logic_10k logic_1k_rc tran_chain_1k tran_post_2k mesh_600 sram_1k sampler_1k ring_1k".split()
SMALL = "opamp_loop chain_analog latch crossing pulse_train".split()
WAYS = {"today": ["ideas=ce-budget,ce-publish"], **{f"loose {l} cap {c}": ["ideas=c-ros3p", f"loose={l}", f"cap={c}"] for l in (25, 60, 150, 400) for c in (1, 2, 4)}}


def one(job):
    name, way = job
    if way == "shares":
        return {"circuit": name, "way": way, "shares": shares.loop_shares(name)[1]}
    done = subprocess.run([DATA + "/build/testbed", "tran", name, "data=" + DATA, *WAYS[way]], capture_output=True, text=True, timeout=1500)
    if done.returncode:
        return {"circuit": name, "way": way, "refused": done.stderr.strip()[-100:]}
    r = json.loads(done.stdout)
    return {"circuit": name, "way": way, "devices": r["size"]["devices"], "errors": [r[w][k] for w in ("error", "error_at_fine") for k in ("rms", "worst")], "counts": r["counts"]}


def judge():
    of = collections.defaultdict(dict)
    for r in map(json.loads, open(sys.argv[2])):
        of[r["circuit"]][r["way"]] = r
    print(f"{'circuit':16}{'awake':>6}{'steps':>7}{'ratio':>7}{'solves':>8}{'replayed':>10}{'full':>7}   cheapest setting that reaches today's rms error; then replayed where the worst error counts as well")
    kept = collections.defaultdict(dict)
    for n, d in of.items():
        today, share = d["today"], d["shares"]["shares"]
        c = today["counts"]
        awake = c["evaluations"] / (today["devices"] * c["iterations"])
        rest = share["step"] + share["other"]

        def price(r, replayed):
            k = r["counts"]
            # Evaluations of all devices, whole ones; today's rounds are its iterations, whatever slept in them.
            rounds = c["iterations"] if r is today else (k["evaluations"] + .75 * k["value_evaluations"]) / r["devices"]
            evaluated = rounds * (awake if replayed else 1) * r["devices"] / c["evaluations"]
            return (share["evaluate"] * evaluated + (share["look"] + share["assemble"]) * rounds / c["iterations"] + share["factor"] * k["factors"] / c["factors"]
                    + share["solve"] * k["solves"] / c["solves"] + rest * (k["steps"] + k["rejected"]) / (c["steps"] + c["rejected"]))

        assert abs(price(today, True) - 1) < 1e-9, (n, price(today, True))

        line = f"{n:16}{awake:6.0%}{c['steps']:7}"
        for what, which in (("rms", (0, 2)), ("all", (0, 1, 2, 3))):
            good = [(price(r, True), w, r) for w, r in d.items() if w.startswith("loose") and "counts" in r and all(r["errors"][k] <= today["errors"][k] for k in which)]
            if not good:
                line += "   none reaches it" if what == "rms" else "   | none"
                continue
            least, way, r = min(good, key=lambda g: g[0])
            kept[what][n] = least
            if what == "rms":
                kept["full"][n] = price(r, False)
                line += f"{r['counts']['steps'] / c['steps']:7.2f}{r['counts']['solves'] / c['solves']:8.2f}{least:10.2f}{kept['full'][n]:7.2f}   {way}"
            else:
                line += f"   | {least:.2f} {way}"
        print(line)
    mean = lambda values: math.exp(sum(map(math.log, values)) / len(values))
    for what in ("rms", "full", "all"):
        for word, names in (("600 transistors and more", LARGE), ("small", SMALL)):
            values = [kept[what][n] for n in names if n in kept[what]]
            if values:
                print(f"{ {'rms': 'replayed', 'full': 'full', 'all': 'replayed, worst error too'}[what]}, {word}: {mean(values):.2f} over {len(values)} of {len(names)}, the most {max(values):.2f}")


def lean():
    """What the verdict leans on: how many devices the method wakes, and one setting for all circuits. Read after the verdict."""
    of = collections.defaultdict(dict)
    for r in map(json.loads, open(sys.argv[2])):
        of[r["circuit"]][r["way"]] = r
    mean = lambda values: math.exp(sum(map(math.log, values)) / len(values))

    def price(d, r, wake):
        c, k, s = d["today"]["counts"], r["counts"], d["shares"]["shares"]
        awake = min(1, wake(c["evaluations"] / (d["today"]["devices"] * c["iterations"]), c["iterations"] / c["steps"]))
        rounds = (k["evaluations"] + .75 * k["value_evaluations"]) / r["devices"]
        return s["evaluate"] * rounds * awake * r["devices"] / c["evaluations"] + (s["look"] + s["assemble"]) * rounds / c["iterations"] + s["factor"] * k["factors"] / c["factors"] + s["solve"] * k["solves"] / c["solves"] + (s["step"] + s["other"]) * (k["steps"] + k["rejected"]) / (c["steps"] + c["rejected"])

    # An iteration that only confirms wakes hardly anybody, and this method has none: its two evaluations then hold all that today's 2 to 2.9 a step wake.
    wakes = {"as today's mean iteration": lambda a, i: a, "all of a step's wakings in its two evaluations": lambda a, i: a * i / 2, "twice those, for the steps are longer": lambda a, i: a * i, "every device": lambda a, i: 1}
    good = {n: [r for w, r in d.items() if w.startswith("loose") and "errors" in r and all(r["errors"][k] <= d["today"]["errors"][k] for k in (0, 2))] for n, d in of.items()}
    for word, wake in wakes.items():
        values = {n: min(price(of[n], r, wake) for r in good[n]) for n in LARGE}
        print(f"{word:50} {mean(values.values()):.2f}, the most {max(values.values()):.2f} {max(values, key=values.get)}")
    print("\none setting for all 15: price as 'all of a step's wakings', then the circuits over 1.05 of today's error in any reading")
    for way in [w for w in WAYS if w != "today"]:
        lost = [n for n, d in of.items() if "errors" not in d[way]]
        if lost:
            print(f"{way:16} no answer on " + ", ".join(lost))
            continue
        values = {n: price(d, d[way], wakes["all of a step's wakings in its two evaluations"]) for n, d in of.items()}
        over = {n: max(e / f for e, f in zip(d[way]["errors"], d["today"]["errors"])) for n, d in of.items()}
        bad = sorted((n for n in over if over[n] > 1.05), key=lambda n: -over[n])
        print(f"{way:16} {mean([values[n] for n in LARGE]):.2f} of 600 and more, {mean([values[n] for n in SMALL]):.2f} small; {len(bad)} over: " + ", ".join(f"{n} {over[n]:.2f}" for n in bad[:6]))


if __name__ == "__main__":
    if sys.argv[1] in ("judge", "lean"):
        {"judge": judge, "lean": lean}[sys.argv[1]]()
    else:
        jobs = [(n, w) for n in SMALL + LARGE for w in WAYS]
        with multiprocessing.Pool(front.JOBS) as pool, open(sys.argv[2], "w") as file:
            for n in SMALL + LARGE:                         # one after the other: several recordings at once exceed the kernel's buffers
                file.write(json.dumps(one((n, "shares"))) + "\n")
            for row in pool.imap_unordered(one, jobs, 1):
                file.write(json.dumps(row) + "\n")
                file.flush()
