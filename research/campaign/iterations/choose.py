#!/usr/bin/env python3
"""Relaxation or Newton on the whole circuit: a choice from the graph alone, and whether the clock agrees. Under timed.sh.

    choose.py [case ...]        PROGRAM: the testbed; REPEATS=3, interleaved; `structure` as the first word: no timing

The rule, written before any case but logic_10k was timed and before digital_pll and caravel_clocking were timed at all (they
were priced): relax if no transistor's channel hangs on a wire mesh cut from the blocks (`tied` = 0) and no block has over 64
unknowns; a circuit without transistors is never relaxed. Killed if it picks the slower method on one large case (1,000
transistors or more) or on over one in ten of all, a case within 10% counting as right either way.
Result (logs/choose_1.txt, a disturbed turn): right on 8 of 8 with 1,000 transistors or more, wrong on 4 of 24 in all
(mesh_600, logic_100, logic_100_rc, chain_analog), so killed by its second condition.
Against ngspice's own loop with KLU on one core; the method that ships beside it may be faster than that.
"""
import json
import os
import re
import statistics
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
import own  # noqa: E402
import cases  # noqa: E402

PROGRAM = os.environ.get("PROGRAM", os.path.join(cases.DATA, "build", "testbed"))
NGSPICE = "/home/claude/work/r4/oracle/ng/bin/ngspice"
LAYOUTS = ("digital_pll", "caravel_clocking")
CASES = ("logic_10k ring_10k digital_pll caravel_clocking logic_1k logic_1k_rc ring_1k sram_1k sampler_1k mesh_600 tran_chain_1k "
         "logic_100 logic_100_rc ring_100 sram_100 sampler_100 tran_chain_100 tran_post_200 mesh_100 opamp_open opamp_loop chain_analog latch crossing").split()


def testbed(*words):
    done = subprocess.run([PROGRAM, "tran", *words, f"data={cases.DATA}"], capture_output=True, text=True, timeout=600)
    return json.loads(done.stdout) if done.returncode == 0 and done.stdout else {"refused": done.stderr.strip()[-120:]}


def structure(case): return testbed(case, "ideas=ci-structure")
def relax(s): return s["devices"] > 0 and s["tied"] == 0 and s["largest"] <= 64


def ngspice(case):
    if case in LAYOUTS:                                       # the matrix batch's deck: the same start, nothing written
        done = subprocess.run([sys.executable, "-I", os.path.join(own.HERE, "..", "matrix", "stock.py"), case, "--no-write"], capture_output=True, text=True, env={**os.environ, "MATRIX_DATA": cases.DATA})
        return json.loads(done.stdout.splitlines()[0])["Transient analysis time"]
    d = cases.describe(case)
    d.watch = d.nodes[:1]
    with tempfile.TemporaryDirectory() as work:
        deck = d.ngspice_deck(os.path.join(work, "out")).replace(".control\n", ".save v(" + d.nodes[0] + ")\n.control\n")
        open(f"{work}/x.cir", "w").write(deck)
        done = subprocess.run([NGSPICE, "-b", "x.cir"], capture_output=True, text=True, cwd=work)
        return float(re.search(r"Transient analysis time = ([0-9.e+-]+)", done.stdout + done.stderr)[1])


if __name__ == "__main__":
    words = sys.argv[1:]
    only = words[:1] == ["structure"]
    chosen = words[only:] or CASES
    own.need([c for c in chosen if c not in LAYOUTS])
    wrong = []
    print(f"{'case':18s} devices largest  tied levels | rule     | ngspice KLU s   relaxation s   (least, most) | faster")
    for case in chosen:
        s = structure(case)
        pick = "relax" if relax(s) else "newton"
        line = f"{case:18s} {s['devices']:7d} {s['largest']:7d} {s['tied']:5.2f} {s['levels']:6d} | {pick:8s} |"
        if only: print(line); continue
        a, b = [], []
        try:
            for _ in range(int(os.environ.get("REPEATS", "3"))):
                a.append(ngspice(case))
                r = testbed(case, "ideas=ci-relax-packed")
                if "refused" in r: raise RuntimeError(r["refused"])
                b.append(r["notes"]["loop_ms"] / 1e3)
            cases.beside_ngspice(case, lambda word: testbed(case, "ideas=ci-relax-packed", word))
        except Exception as e:                                # a case one side cannot run is Newton's
            print(line, "not relaxed:", str(e)[:90], flush=True)
            if pick == "relax": wrong.append((case, s["devices"]))
            continue
        x, y = statistics.median(a), statistics.median(b)
        right = abs(x / y - 1) < .1 or (y < x) == (pick == "relax")
        if not right: wrong.append((case, s["devices"]))
        print(f"{line} {x:9.4f} ({min(a):.4f}, {max(a):.4f}) {y:9.4f} ({min(b):.4f}, {max(b):.4f}) | {x / y:6.2f}x {'' if right else 'WRONG'}", flush=True)
    if not only: print(f"{len(wrong)} wrong of {len(chosen)}: {wrong}")
