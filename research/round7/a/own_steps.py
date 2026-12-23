#!/usr/bin/env python3
"""Every net on its own step (ideas/r7a-clocks.cpp) against ngspice's steps: visits, total error, price (B.md, Line).

    python3 own_steps.py <case>,... "<name=value ...>" ...      in research/testbed; one row for each case and setting

Error: the campaign's rule for an idea with steps of its own, run and ngspice's both read at the fine run's times, over
ngspice's plus the resolution; `finer`, the same against the second reference where there is one. Price: A's parts in ms as
measured at home over A's own counts here (A-thin of combined.py), times ours; the unit of each is in the table of B.md.
"""
import concurrent.futures
import os
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(HERE, "..", "..", "testbed"), os.path.join(HERE, "..", "..", "campaign", "combined")]
import combined  # noqa: E402
import testbed  # noqa: E402

PARTS = {"digital_pll_use": dict(solve=1250, evaluate=727, assemble=503, bound=124, test=103, publish=78),
         "caravel_clocking_use": dict(solve=1740, evaluate=875, assemble=742, bound=170, test=132, publish=109),
         "logic_10k": dict(solve=92, evaluate=92, assemble=55, bound=16, test=14, publish=9)}
SCATTERED, TICK, NET = 1.3, 3e-3, 1e-5      # B.md: visits by a list; ms a tick; ms a net


def one(job):
    case, row, options = job
    if row != "clocks":
        ideas, options = ((), {}) if row == "ngspice" else combined.ROWS[row]
        return testbed.run("tran", case, ideas, None, **options)
    try:
        return testbed.run("tran", case, ("r7a-clocks",), None, **options)
    except Exception as error:                      # noqa: BLE001: a refusal is a result
        return {"refused": str(error)[-200:]}


def total(r, base):
    return max(r["error_at_fine"][n] / base["error_at_fine"][n] for n in ("worst", "rms")) / (1 + testbed.RESOLUTION)


def price(case, r, a):
    c, n, p = a["counts"], r["notes"], PARTS.get(case)
    if not p:
        return ""
    devices = a["size"]["devices"]
    entries = c["solve_entries"] + c["product_entries"] + c["vector_entries"]
    visits = n["device_visits"] + n["catching_up"]
    ours = {"evaluate": p["evaluate"] * r["counts"]["evaluations"] / c["evaluations"],
            "assemble": SCATTERED * p["assemble"] * n["device_iterations"] / (c["iterations"] * devices),
            "test": SCATTERED * p["test"] * r["counts"]["tests"] / c["tests"],
            "bound": SCATTERED * (p["bound"] + p["publish"]) * visits / (c["steps"] * devices),
            "solve": SCATTERED * p["solve"] * (n["lu_products"] + n["sweep_entries"] + n["product_entries"] + n["vector_entries"]) / entries,
            "ticks": TICK * n["ticks"] + NET * n["unit_visits"]}
    whole = sum(ours.values())
    return " | ms " + " ".join(f"{k} {v:.0f}" for k, v in ours.items()) + f" = {whole:.0f} of {sum(p.values())}: {whole / sum(p.values()):.2f}"


cases = sys.argv[1].split(",")
settings = [dict(w.split("=") for w in s.split()) for s in sys.argv[2:]] or [{}]
jobs = [(c, row, {}) for c in cases for row in (("ngspice", "A-thin") if c in PARTS else ("ngspice",))] + [(c, "clocks", s) for c in cases for s in settings]
over = {}
with concurrent.futures.ThreadPoolExecutor(int(os.environ.get("JOBS", os.cpu_count()))) as pool:
    results = dict(zip([(c, row, str(s)) for c, row, s in jobs], pool.map(one, jobs)))
for case in cases:
    base, a = results[case, "ngspice", "{}"], results.get((case, "A-thin", "{}"))
    size, steps = base["size"], base["counts"]["steps"]
    e = base.get("error_at_fine")
    print(f"{case}: {size['devices']} transistors, {size['unknowns']} unknowns, {steps} steps, {base['counts']['iterations']} iterations"
          + (f", ngspice's total error worst {1e3 * e['worst']:.3f} rms {1e3 * e['rms']:.4f} mV" if e else ", no fine run")
          + (f"; A: evaluations {a['counts']['evaluations']}, solves {a['counts']['solves']}" + (f", error over ngspice's {total(a, base):.3f}" if e else "") if a else ""), flush=True)
    for s in settings:
        r, name = results[case, "clocks", str(s)], " ".join(f"{k}={v}" for k, v in s.items()) or "as it is"
        if "refused" in r:
            print(f"  {name:34s} refused: {r['refused'].strip()}", flush=True)
            over[name] = max(over.get(name, 0), 99)
            continue
        n = r["notes"]
        devices, nodes = n["device_visits"] + n["catching_up"], n["node_visits"] + n["caught_nodes"]
        share = total(r, base) if e else None
        over[name] = max(over.get(name, 0), share or 0)
        print(f"  {name:34s} visits {(devices + nodes) / ((size['devices'] + size['unknowns']) * steps):.3f} (transistors {devices / size['devices'] / steps:.3f} nodes {nodes / size['unknowns'] / steps:.3f}, mesh {n['mesh_visits'] / size['unknowns'] / steps:.3f})"
              f" ticks {n['ticks']:.0f} back {n['taken_back']:.0f} evaluations {r['counts']['evaluations'] / size['devices'] / steps:.3f} sweeps a factor {n['sweeps'] / max(1, n['factors']):.1f}"
              + (f" | error {share:.2f} of the limit (worst {1e3 * r['error_at_fine']['worst']:.2f} rms {1e3 * r['error_at_fine']['rms']:.4f} mV)" if e else "") + (price(case, r, a) if a else ""), flush=True)
if len(cases) > 1:
    for name, worst in over.items():
        print(f"worst of {len(cases)} cases, {name}: {worst:.2f} of the limit")
