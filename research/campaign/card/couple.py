#!/usr/bin/env python3
"""Dependent rounds of a window of steps, by how its lanes are coupled in time. Run in research/testbed.

    python3 ../campaign/card/couple.py <case> <width,width,...> <variant> ...
A variant is `sweep` (solves in a row), `sweep+` (accepted lanes hand their update on, as a solve at once does), or
by:stop[:mean] of ideas/cg-couple.cpp. A variant that ends in `!` keeps ngspice's grid (strict=1); one that ends in `!!` also publishes the point after the last update (ce-publish). `in all` = rounds + applications: evaluations and applications that wait for
each other. by=exact is the check: it must need one application a round and the rounds of `sweep+`.
"""
import json, os, subprocess, sys
DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
case, widths = sys.argv[1], sys.argv[2].split(",")
# An old program ignores the switches it does not know and prints a table all the same (it did, twice).
if subprocess.run(["make", "-q", f"DATA={DATA}"], capture_output=True).returncode: sys.exit("the program is older than its source: make first")
print(f"{case:15} {'width':>5} {'variant':34} {'steps':>5} {'rej':>4} {'rounds':>6} {'evals/dev':>9} {'applied':>8} {'a round':>7} {'most':>5} {'in all':>7} {'worst':>9} {'rms':>10} {'moved':>7} added error (worst, rms) on its own grid")
for width in widths:
    for variant in sys.argv[3:]:
        options, name = [], variant
        after, strict, variant = variant.endswith("!!"), variant.endswith("!"), variant.rstrip("!")
        if width != "1" or not variant.startswith("sweep"): options = ["ideas=r5w-W", f"width={width}"]
        if variant == "sweep+": options.append("carry_accepted=1")
        elif variant != "sweep":
            by, stop, *mean = variant.split(":")
            if by.endswith("+mesh"): by = by[:-5]; options.append("mesh=1")     # one matrix a supply mesh, for the whole run
            by, *more = by.split("@")                       # pencil@alpha=1e-3@near=0.1: options of the program
            options += more
            by, _, chain = by.partition("~")            # block~2: only blocks of at most two unknowns coupled in time
            if chain: options.append(f"chain={chain}")
            by, _, flow = by.partition("/")             # block/4: groups of four levels in signal order
            if flow: options.append(f"flow={flow}")
            options[0] += ",cg-couple"
            options += [f"by={by}", f"stop={stop}"] + [f"mean={m}" for m in mean]
        options += ["added=1"] + ["strict=1"] * strict
        if after: options = [o + ",ce-publish" if o.startswith("ideas=") else o for o in options] if options and options[0].startswith("ideas=") else ["ideas=ce-publish"] + options
        try:
            done = subprocess.run([f"{DATA}/build/testbed", "tran", case, f"data={DATA}"] + options, capture_output=True, text=True, timeout=5400)
        except subprocess.TimeoutExpired:
            print(f"{case:15} {width:>5} {name:34} over 90 minutes", flush=True); continue
        if done.returncode:
            print(f"{case:15} {width:>5} {name:34} {done.stderr.strip()[-90:]}", flush=True); continue
        d = json.loads(done.stdout); c, n, e = d["counts"], d["notes"], d.get("error", {"worst": 0, "rms": 0})
        a = int(n.get("applications", 0))
        print(f"{case:15} {width:>5} {name:34} {c['steps']:5} {c['rejected']:4} {c['rounds']:6} {c['evaluations'] / d['size']['devices']:9.0f} {a:8} {a / c['rounds']:7.1f} {int(n.get('most', 0)):5} {a + c['rounds']:7} {e['worst']:9.5f} {e['rms']:10.7f} {d.get('grid_moved', -1):7.2g} {'%.2e %.2e' % (d['added']['worst'], d['added']['rms']) if 'added' in d else '-':19} {'' if 'blocks' not in n else 'blocks %d, largest %d, levels %d, entries %d, step factors %d, rail %d, flow levels %d' % (n['blocks'], n['largest_block'], n['block_levels'], n['block_entries'], n.get('step_factors', 0), n.get('rail_unknowns', 0), n.get('flow_levels', 0)) + ', unknowns in blocks to 2, 8, 64: %d %d %d' % tuple(n.get(f'unknowns_to_{b}', 0) for b in (2, 8, 64)) + ('; shifts made %d in %d batches, entries held %d, condition %.1e, wrong %.0e' % (n['shifts'], n.get('batches', 0), n['held_entries'], n.get('condition', 0), n.get('wrong_in_time', 0)) if 'shifts' in n else '')}", flush=True)
