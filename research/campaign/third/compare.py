#!/usr/bin/env python3
"""Third order beside candidate A: errors, steps, iterates, loop.

    python3 compare.py <case>,... "<name=value ...>" ...        TESTBED_DATA=<folder> with the program built

A is `a-timed` as it is; each setting is `a-timed` with those options. Error: against the fine reference, worst and rms, at the
run's own points (cubic through the reference) and along the run's lines at the reference's times; `share`: the largest of the
four over A's. The loop's seconds mean something only under timed.sh.
"""
import json
import math
import os
import subprocess
import sys

DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
PROGRAM = os.path.join(DATA, "build", "testbed")


def run(case, options):
    done = subprocess.run([PROGRAM, "tran", case, "data=" + DATA, "ideas=a-timed", *options.split()], capture_output=True, text=True, timeout=1800)
    return json.loads(done.stdout) if done.returncode == 0 else {"refused": done.stderr.strip()[-160:]}


def share(r, a):
    if "error" not in a:
        return None
    return {f"{'own' if where == 'error' else 'lines'} {n}": r[where][n] / max(a[where][n], 1e-30) for where in ("error", "error_at_fine") for n in ("worst", "rms")}


def main():
    settings, worst, loops = sys.argv[2:], {}, {}
    for case in sys.argv[1].split(","):
        a = run(case, "")
        if "refused" in a:
            print(case, "A refused", a["refused"]); continue
        c = a["counts"]
        held = f"longest {c['capped']} corner {c['at_breakpoint']} error {c['by_error']} doubling {c['by_growth']}"
        print(f"{case}: A {c['steps']} steps ({held}; {c['rejected']} rejected), {c['iterations']} iterates, {c['evaluations']} evaluations, loop {a['notes']['loop_s'] * 1e3:.1f} ms"
              + (f"; error worst {1e3 * a['error_at_fine']['worst']:.3f} rms {1e3 * a['error_at_fine']['rms']:.4f} mV" if "error" in a else "; no fine run"), flush=True)
        for s in settings:
            r = run(case, s)
            if "refused" in r:
                print(f"  {s:34s} refused: {r['refused']}", flush=True); worst[s] = 99; continue
            d, e = r["counts"], share(r, a)
            loops.setdefault(s, []).append(r["notes"]["loop_s"] / a["notes"]["loop_s"])
            most = max(e.values()) if e else float("nan")
            if e:
                worst[s] = max(worst.get(s, 0), most)
            print(f"  {s:34s} steps {d['steps'] / c['steps']:.3f} ({d['steps']}, {d['rejected']} rejected) iterates {d['iterations'] / c['iterations']:.3f} evaluations {d['evaluations'] / max(1, c['evaluations']):.3f} loop {loops[s][-1]:.3f}"
                  + (f" | share {most:.3f} (" + ", ".join(f"{k} {v:.2f}" for k, v in e.items()) + ")" if e else "")
                  + (f" third {r['notes']['by_third'] / (r['notes']['by_third'] + r['notes']['by_trapezoid']):.2f}" if "by_third" in r["notes"] else ""), flush=True)
    for s in settings:
        print(f"all: {s}: worst share {worst.get(s, float('nan')):.3f}, loop geometric mean {math.exp(sum(map(math.log, loops[s])) / len(loops[s])) if loops.get(s) else float('nan'):.3f}")


if __name__ == "__main__":
    main()
