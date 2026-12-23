#!/usr/bin/env python3
"""The combined run: whole candidates side by side, one measure. Speed-ups are never multiplied.

    python3 combined.py [--rows A,A3,...] [--cases logic_10k,...] [--set volts=0 ...] [--split] [--save <file>]

A row is a set of ideas that run together (ROWS). For each case: ngspice's own counts, then each row's; the class of
accuracy (CAMPAIGN.md: share of the limit on the added error, `total` where a row steps by its own rule); modelled time
of the loop on 1, 16 and 32 cores and with a card (price.py; ci-relax carries its own path of dependent blocks), and with
--split where it goes. A row is `worse` on its worst case. TESTBED_DATA as everywhere.
"""
import argparse
import json
import math
import os
import sys
from concurrent.futures import ThreadPoolExecutor

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "testbed"))
import cases  # noqa: E402
import price  # noqa: E402
import testbed  # noqa: E402

REPLAY = ("ce-budget", "ce-certify", "ce-publish")
STOP = {"volts": 0, "share": 1e-5, "relative": 1}              # the matrix batch's stop, with ce-publish only
THIN = {"incomplete": 1e-3, **STOP}
WINDOW = lambda width: {"width": width, "strict": 1}
HELD = {"by": "pencil", "segment": 2, "thin": 3e-2, "single": 1, "near": 0.05}     # the card batch's form for layouts, frozen there
ROWS = {
    "ngspice": ((), {}),
    # Each alone.
    "budget": (("ce-budget",), {}),
    "R1": (("r5t-R1",), {}),
    "R1-certify": (("r5t-R1", "ce-certify"), {}),
    "publish": (("ce-publish",), {}),
    "publish-Y5c": (("ce-publish", "Y5c"), STOP),
    "publish-thin": (("ce-publish", "mx-incomplete"), THIN),
    "publish-P3": (("ce-publish", "r3-P3"), {}),
    "publish-W8": (("ce-publish", "r5w-W"), WINDOW(8)),
    # A: Newton on one system, step by step or on a window.
    "A-LU": (REPLAY, {}),
    "A-P3": ((*REPLAY, "r3-P3"), {}),
    "A-Y5c": ((*REPLAY, "Y5c"), STOP),
    "A-thin": ((*REPLAY, "mx-incomplete"), THIN),
    "A-thin-early": (("ce-budget", "ce-certify", "ce-early", "ce-publish", "mx-incomplete"), THIN),
    "A-LU-W8": ((*REPLAY, "r5w-W"), WINDOW(8)),
    "A-LU-W16": ((*REPLAY, "r5w-W"), WINDOW(16)),
    "A-thin-W8": ((*REPLAY, "mx-incomplete", "r5w-W"), {**THIN, **WINDOW(8)}),
    "A-thin-W16": ((*REPLAY, "mx-incomplete", "r5w-W"), {**THIN, **WINDOW(16)}),
    # A-thin with one part left out. Without ce-publish the stop has no class, and the window is never run.
    "less-budget": (("ce-publish", "mx-incomplete"), THIN),
    "less-certify": (("ce-budget", "ce-publish", "mx-incomplete"), THIN),
    "less-publish": (("ce-budget", "ce-certify", "mx-incomplete"), {"incomplete": 1e-3}),
    # A window whose steps are solved all at once: without a replay, with it in each lane, and across lanes (window.py).
    **{f"at-once-W{w}{'-' + r if r else ''}{'-held' if held else ''}": (("ce-publish", "r5w-W", "cg-couple", *{"": (), "budget": ("ce-budget",), "lanes": ("ce-lanes",)}[r]), {**WINDOW(w), "stop": 1e-3, **(HELD if held else {"by": "block"})})
       for w in (8, 16, 32) for r in ("", "budget", "lanes") for held in (False, True)},
    # B: blocks and a window.
    "B-relax": (("ci-relax",), {}),
    # The two as programs (time.py has their seconds).
    "A-program": (("a-timed",), {}),
    "A-program-held": (("a-timed",), {"factor": "held"}),
    "A-program-exact": (("a-timed",), {"factor": "exact"}),
    "A-program-4": (("a-timed",), {"threads": 4}),
    # The program with one part left out or put back to what it replaces.
    "A-no-replay": (("a-timed",), {"replay": "none"}),
    "A-vntol": (("a-timed",), {"replay": "vntol"}),
    "A-no-publish": (("a-timed",), {"publish": 0}),
    "A-no-certify": (("a-timed",), {"certify": 0}),
    "A-whole-L": (("a-timed",), {"incomplete": 0}),
    "B-program": (("ci-relax-timed",), {}),
}
# ngspice 45.2 with KLU on one core of the machine the prices are for: transient, loading, factor, solve, in seconds
# (campaign matrix, logs/real_1_stock.jsonl, means of two runs). Threads speed up its loading alone.
MACHINE = "AMD EPYC 9655P"
NGSPICE = {"logic_10k": (7.207, 2.719, 3.962, 0.0783), "digital_pll": (3.259, 1.417, 1.611, 0.0662), "caravel_clocking": (2.897, 1.411, 1.243, 0.0680)}
LOAD_US = 0.892     # ngspice's loading a transistor and iteration there, from logic_10k: a floor for the cases not run on it


def stock_ms(case, base, cores):
    """ngspice's transient on so many cores, and whether it is only a floor (its loading priced, its matrix left out)."""
    if NGSPICE.get(case):
        whole, load, _, _ = NGSPICE[case]
        return (whole - load + load / cores) * 1e3, False
    return base["counts"]["evaluations"] * LOAD_US / 1e3 / cores, True


CASES = ("logic_10k", "sram_10k", "ring_10k", "tran_chain_10k", "tran_post_2k", "logic_1k", "opamp_loop", "opamp_open", "chain_analog", "sleeper", "latch", "crossing", "snap", "crowd")
# They bring a loop of their own that takes ngspice's step rule: judged by added error where they take as many steps.
NGSPICE_RULE = {"ci-relax", "ci-relax-timed", "a-timed", "a-wires"}
SHOWN = {"steps": "steps", "rejected": "rej", "rounds": "rounds", "iterations": "lanes", "evaluations": "evals", "value_evaluations": "values", "factors": "factors", "solves": "sweeps"}


def one(case, row, prices, settings):
    ideas, options = ROWS[row]
    try:
        r = testbed.run("tran", case, ideas, prices, keep_rounds=True, added=1, **({"evaluation_us": prices.evaluation} if "ci-relax" in ideas else {}), **{**options, **({} if row == "ngspice" else settings)})
    except testbed.Refused as why:
        return {"refused": str(why)}
    rounds = r.pop("rounds")
    attempts = r["counts"]["steps"] + r["counts"]["rejected"]
    if set(ideas) & {"a-timed", "a-wires", "ci-relax-timed"}:
        r["modelled"] = dict.fromkeys(("1", "16", "32", "card"), math.nan)      # nothing is modelled where a program is timed
    elif "ms_1" in r["notes"]:
        r["modelled"] = {"1": r["notes"]["ms_1"], "16": r["notes"]["ms_16_barriers"], "32": r["notes"]["ms_32_barriers"], "card": math.nan}
    elif max((len(lanes) for _, lanes in rounds), default=1) == 1:
        r["split"] = {c: {k: v if k == "cores used" else v / 1e3 for k, v in price.split(prices, rounds, r["size"], attempts, c).items()} for c in (1, 16, 32)}
    return r


def main():
    parser = argparse.ArgumentParser(usage=__doc__)
    parser.add_argument("--rows", default="A-LU,A-P3,A-Y5c,A-thin,A-thin-early,A-LU-W8,A-thin-W8,A-thin-W16,B-relax,A-program,A-program-held,A-program-exact,B-program")
    parser.add_argument("--cases", default=",".join(CASES))
    parser.add_argument("--set", nargs="*", default=[])
    parser.add_argument("--split", action="store_true")
    parser.add_argument("--save")
    a = parser.parse_args()
    testbed.build()
    prices, headers, settings = price.Prices(), testbed.headers(), dict(s.split("=", 1) for s in a.set)
    rows = list(dict.fromkeys(["ngspice"] + a.rows.split(",")))
    out, worst = {}, dict.fromkeys(rows, (0, ""))
    for case in a.cases.split(","):
        with ThreadPoolExecutor(os.cpu_count()) as pool:
            done = dict(zip(rows, pool.map(lambda row: one(case, row, prices, settings), rows)))
        base = done["ngspice"]
        stock = {c: stock_ms(case, base, c) for c in (1, 16, 32)}
        print(f"\n{case}: {base['size']['devices']} transistors, {base['size']['unknowns']} unknowns; ngspice with KLU " + ("at least " if stock[1][1] else "")
              + ", ".join(f"{ms:.0f}" for ms, _ in stock.values()) + f" ms on 1, 16, 32 cores ({MACHINE}; its threads load, one factors and solves" + ("; loading alone, priced" if stock[1][1] else "") + f")\n  {'':22s}" + "".join(f"{s:>9s}" for s in SHOWN.values()) + " | of limit | ms on 1, 16, 32 cores, card | ngspice over it on 1, 16, 32 | notes")
        for row, r in done.items():
            if "refused" in r:
                print(f"  {row:22s} refused: {r['refused']}")
                worst[row] = (math.inf, case)
                continue
            r["accuracy"] = testbed.accuracy(base, r, testbed.own_steps([headers[i] for i in ROWS[row][0] if i not in NGSPICE_RULE]))
            share = r["accuracy"]["share"]
            if row != "ngspice":
                worst[row] = max(worst[row], (share, case))
            print(f"  {row:22s}" + "".join(f"{r['counts'][c]:9d}" for c in SHOWN) + f" | {share:6.3f}{' total' if r['accuracy']['grid'] == 'moved' else ''}{' OVER' if share > 1 and row != 'ngspice' else ''} | "
                  + " ".join(f"{r['modelled'][k]:8.1f}" for k in ("1", "16", "32", "card")) + " | " + " ".join(f"{stock[c][0] / r['modelled'][str(c)]:6.1f}" for c in stock) + " | " + " ".join(f"{k} {v:.3g}" for k, v in r["notes"].items() if k in ("certified", "certified_update", "early", "evaluated_again", "sweeps_of_steps", "path_ms", "applications", "given_up", "taken_from_a_lane", "moved")), flush=True)
        if a.split:
            for cores in (1, 16, 32):
                names = ("evaluation", "test", "stamps", "form", "factor", "sweeps", "krylov", "team", "step")
                print(f"    ms on {cores:2d} cores  " + "".join(f"{n:>11s}" for n in names) + "  cores used")
                for row, r in done.items():
                    if "split" in r:
                        print(f"    {row:22s}" + "".join(f"{r['split'][cores][n]:11.2f}" for n in names) + f"  {r['split'][cores]['cores used']}")
        out[case] = done
    print("\nclass, by the worst case")
    for row in rows[1:]:
        share, case = worst[row]
        print(f"  {row:22s} {'worse' if share > 1 else 'no worse'}: {share:.3f} of the limit on {case}")
    if a.save:
        json.dump(out, open(a.save, "w"))


if __name__ == "__main__":
    main()
