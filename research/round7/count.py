#!/usr/bin/env python3
"""Counts of r7b-whole beside today's window on one case, with the price of both on an H100. In research/testbed:

    python3 ../round7/count.py <case> <form> ...        forms: today:<W>  ghost:<wide>  corner:<wide>  session:<wide>  bend

Both sides solve by plain GMRES to 1e-3 with the same preconditioner (blocks; on a layout one held matrix a step length, in
pairs of steps), so the kept polynomial is on neither. Class: run.py's rule (testbed.accuracy), and besides, whatever the steps, the distance
from the converged solution on the run's own steps must be inside the limit; on a layout that distance alone.

The price is ../campaign/paths/ranges.py's (measured: launch 3.33 us, wait 6.9 us, evaluation; counted: bytes, low = every
byte once in order, high = scattered 8 bytes a 32-byte sector), with what a wide window needs changed: work is charged for
the steps really open, not for width x rounds. The ghost's walk: a visit of a block is 10 dependent steps of 0.106 us and
356 bytes a transistor; high: a dependent step more an unknown of the largest block, and twice the bytes; a supply mesh costs a
barrier of 5 us a visit. Reading the grid off the ghost: 1 us a step. Its tables: one evaluation a knot. A layout's set-up (the
held matrices, the same for both) is left out.
"""
import json, os, subprocess, sys
import numpy as np
sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__)); CAMPAIGN = os.path.join(HERE, "..", "campaign")
sys.path[:0] = [os.path.join(CAMPAIGN, "paths"), os.path.join(CAMPAIGN, "card"), os.getcwd()]
import price, sizes, testbed  # noqa: E402
GHOST = ["uniform=0.4", "oneway=1", "visits=2", "cubic=0", "knots=0.05"]
LAYOUT = ["by=pencil", "segment=2", "near=0.05"]
HELD = {"digital_pll_use": 157319, "caravel_clocking_use": 121552}  # entries of the thinned inverse at 3e-2 (card/layouts.txt)
THINNED = ["by=pencil", "segment=2", "near=0.05", "thin=3e-2", "single=1"]    # the card batch's form for a layout


def cost(z, rounds, lanes, evals, applied, open_steps, walk, mesh, layout, knots=0, steps=0, held=0, patch=None, r=price.ROWS["H100"]):
    """(low, high) in ms. lanes: steps evaluated, summed over rounds. open_steps: steps under a solve, summed over applications."""
    n, d, e, m = z["unknowns"], z["devices"], z["entries"], z["largest"]
    big, per, awake = m > 2 and not layout, applied / rounds, evals / rounds
    xs, ys = zip(*r["evaluation"])
    launch = 163840                                             # whole launches of this size, the rest as measured
    evaluation = rounds * (awake // launch * float(np.interp(launch, xs, ys)) + float(np.interp(awake % launch, xs, ys)) * (awake % launch > 0))
    launches = rounds * 27 + applied * (10 if layout else 7)
    waits = 3 * rounds + applied
    out = []
    for far, hard in ((1, 0), (4, 1)):
        device = evals * (922 + far * 232)
        node = lanes * (n * 125 + e * 16 + z["blocks"] * 64 + far * (n * 72 + z["free"] * 32 + z["items"] * 8 + z["blocks"] * 64))
        blocks = 2 * held * 8 if layout else z["squares"] * 16 if big else z["blocks"] * 64
        apply = blocks + e * 16 + n * 56 + far * (n * 24 + e * 8 + (2 * held * 4 if layout else 0)) + 2 * n * ((per + 1) / 2 * 24 + 16)
        t = (device + node + open_steps * apply) / r["copy"] + evaluation + launches * r["launch"] + waits * r["wait"] + lanes * 6 * r["step"]
        if not layout:                                          # blocks walk their steps in one thread
            t += open_steps * (2 * r["step"] + 2 * (((1.6 if hard else r["step"] + m * .0041)) if big else r["step"]))
            if big: t += rounds * m * (1.6 if hard else 2 * r["step"]) + 2 * z["squares"] * m * lanes / 17e6
        if patch:                                               # sums over the steps of all rounds; an application reads each step's share
            size = {key: patch["patch_" + key] / lanes for key in ("rows", "entries", "squares", "cubes")}
            each = size["entries"] * 12 + size["squares"] * 4 + size["rows"] * 32 + far * (size["entries"] * 8 + size["rows"] * 16)
            t += open_steps * each / r["copy"] + applied * 2 * (1 + hard) * r["launch"]
            t += lanes * (size["entries"] * 32 + size["squares"] * 12) / r["copy"] + 2 * size["cubes"] * lanes / 17e6    # chosen and inverted once a round
            t += rounds * (4 * r["launch"] + patch["patch_largest"] * (1.6 if hard else 2 * r["step"]))
        if walk:
            t += walk * (10 * r["step"] + hard * m * r["step"] + 5 * mesh) + (1 + hard) * walk * d * 356 / r["copy"] + steps + knots * .000555
        out.append(t / 1e3)
    return out


def run(case, options):
    done = subprocess.run([testbed.PROGRAM, "tran", case, f"data={testbed.DATA}", "added=1", "say=1"] + options, capture_output=True, text=True)
    if done.returncode: print(f"{case} {' '.join(options)}: {done.stderr.strip()[-200:]}", flush=True); return None, ""
    return json.loads(done.stdout), done.stderr


def main():
    if subprocess.run(["make", "-q", f"DATA={testbed.DATA}", f"BUILD={os.path.dirname(testbed.PROGRAM)}"], capture_output=True).returncode: sys.exit("the program is older than its source: make first")
    case, *forms = sys.argv[1:]
    layout = case.endswith("_use")
    solve = LAYOUT if layout else ["by=block"]
    z = sizes.sizes(case)
    print(case, {k: z[k] for k in ("devices", "unknowns", "blocks", "largest")}, flush=True)
    base, _ = run(case, [])
    c = base["counts"]
    print(f"{case} ngspice's loop: {c['steps']} steps, {c['rejected']} rejected, {c['iterations'] / c['steps']:.2f} iterations a step, from ngspice {base.get('from_ngspice')}, error {base.get('error_at_fine')}", flush=True)
    if "error" not in base:                                     # no fine run: held to ngspice's own distance alone, the stricter half
        base["error"], base["error_at_fine"] = {"worst": 0., "rms": 0.}, {"worst": 1., "rms": 1.}
    print(f"{'form':14} {'steps':>5} {'cuts':>4} {'rounds':>6} {'applied':>7} {'waits':>6} {'evals':>6} {'solved':>7} {'H100, ms':>14} {'walk':>5} {'ghost off by':>13}  class   (evals: a transistor and step; solved: applications a step)")
    for form in forms:
        kind, _, wide = form.partition(":")
        wide, *more = wide.split(":")
        if kind in ("held", "patch"): options = ["ideas=r5w-W,cg-couple,ce-publish", f"width={wide}", "strict=1", "stop=1e-3"] + THINNED + (["patch=0.3"] if kind == "patch" else [])
        elif kind == "today": options = ["ideas=r5w-W,cg-couple,ce-publish", f"width={wide}", "strict=1", "stop=1e-3"] + solve
        else: options = ["ideas=r7b-whole", "rest=0.1", f"wide={wide or 0}"] + (["bend=1"] if kind == "bend" else ["krylov=1", "stop=1e-3"] + solve) + {"ghost": ["ghost=1"] + GHOST, "bend": ["ghost=1"] + GHOST, "corner": ["ghost=2"], "session": ["ghost=4"]}[kind]
        d, log = run(case, options + more)
        if not d: continue
        c, n = d["counts"], d["notes"]
        applied = n.get("applications", 0)
        lanes = c["iterations"]
        solved = n.get("step_applications") if kind not in ("today", "held", "patch") else applied * lanes / c["rounds"]
        walk = n.get("ghost_walk", 0) if kind in ("ghost", "bend") else 0
        low, high = cost(z, c["rounds"], lanes, c["evaluations"], applied, solved or 0, walk, layout, layout, n.get("table_knots", 0) if walk else 0, c["steps"], HELD.get(case, 0), n if kind == "patch" else None)
        if "error" not in d or layout: d["error"], d["error_at_fine"] = {"worst": 0., "rms": 0.}, {"worst": 1., "rms": 1.}
        a = testbed.accuracy(base, d)
        # The grid's own steps are solved again to rounding as well, whatever the steps (`added`): held to the same limit.
        if d.get("added"): a["share"] = max(0 if layout else a["share"], max(d["added"][k] / max(base["added"][k], testbed.SHARE * base["error"][k]) for k in ("worst", "rms")))
        elif layout: a["share"] = 99
        print(f"{form:14} {c['steps']:5} {n.get('cuts', 0):4} {c['rounds']:6} {applied:7.0f} {c['rounds'] + applied:6.0f} {c['evaluations'] / z['devices'] / c['steps']:6.2f} {(solved or 0) / c['steps']:7.1f} {low:6.1f} to {high:5.1f} {walk:5} {n.get('ghost_worst', 0):6.3f} {n.get('ghost_rms', 0):6.4f}  {'no worse' if a['share'] <= 1 else 'WORSE'} {a['share']:.3f}, added {(d.get('added') or {}).get('worst')}", flush=True)
        if kind == "patch": print("    " + ", ".join(f"{k} a step {n['patch_' + k] / lanes:.0f}" for k in ("rows", "clusters", "entries", "squares")) + f", largest {n['patch_largest']:.0f}; held entries {n.get('held_entries')}, shifts {n.get('shifts')}", flush=True)
        if "--rounds" in sys.argv or form.endswith(":0"): print("    " + "\n    ".join(log.strip().split("\n")[:24]), flush=True)


main()
