#!/usr/bin/env python3
"""The error of a setting against candidate A's, by many pairs at tolerances moved a little, for the setting takes steps of its own.

    python3 judge.py <case>,... "<name=value ...>" [pairs=60] [jobs=4]        TESTBED_DATA=<folder>

One run says little where the grid moves: tolerances off by 0.1% move an error by several percent on some decks (campaign matrix, `whole`).
So both sides run at the same scales, 0.999 to 1.001 in equal steps, and four errors are read against the fine reference: worst and
rms, at the run's own points and along lines. Of each: the mean of ours over the mean of A's less one, its standard error from
twenty blocks of neighbours. met: under +0.5% by two standard errors; over: over it by two; else open.
"""
import concurrent.futures
import json
import os
import statistics as st
import subprocess
import sys

DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
LIMIT = .005


def run(job):
    case, options = job
    done = subprocess.run([os.path.join(DATA, "build", "testbed"), "tran", case, "data=" + DATA, "ideas=a-timed", *options.split()], capture_output=True, text=True, timeout=3000)
    if done.returncode:
        return None
    r = json.loads(done.stdout)
    return [r[where][n] for where in ("error", "error_at_fine") for n in ("worst", "rms")] + [r["counts"][k] for k in ("steps", "rejected", "iterations", "evaluations")] if "error" in r else None


def main():
    more = dict(w.split("=") for w in sys.argv[3:])
    pairs, jobs = int(more.get("pairs", 60)), int(more.get("jobs", os.cpu_count()))
    scales = [.999 + .002 * k / (pairs - 1) for k in range(pairs)]
    verdicts = {}
    with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
        for case in sys.argv[1].split(","):
            wanted = [(case, f"{o} scale={s:.8f}") for s in scales for o in ("", sys.argv[2])] + [(case, ""), (case, sys.argv[2])]
            got = list(pool.map(run, wanted))
            a, b, one = got[0:-2:2], got[1:-2:2], got[-2:]
            both = [(x, y) for x, y in zip(a, b) if x and y]
            if len(both) < 40 or not all(one):
                print(f"{case}: {len(both)} pairs, refused elsewhere", flush=True); verdicts[case] = "over"; continue
            worst, line = "met", []
            for i, name in enumerate(("own worst", "own rms", "lines worst", "lines rms")):
                base = st.mean(x[i] for x, _ in both)
                d = [(y[i] - x[i]) / base for x, y in both]
                n = len(d) // 20
                blocks = [st.mean(d[k * n:(k + 1) * n]) for k in range(20)]
                mean, error = st.mean(d), st.stdev(blocks) / 20 ** .5
                verdict = "met" if mean + 2 * error <= LIMIT else "over" if mean - 2 * error > LIMIT else "open"
                worst = max(worst, verdict, key=["met", "open", "over"].index)
                line.append(f"{name} {1 + mean:.3f}+-{error:.3f} (one run {one[1][i] / one[0][i]:.3f})")
            verdicts[case] = worst
            ratio = [sum(y[i] for _, y in both) / max(1, sum(x[i] for x, _ in both)) for i in (4, 6, 7)]
            print(f"{case}: {worst.upper()}  {len(both)} pairs; " + "; ".join(line) + f" | A's rms {1e3 * one[0][1]:.4f} mV | steps {ratio[0]:.3f} iterates {ratio[1]:.3f} evaluations {ratio[2]:.3f}", flush=True)
    print("summary:", {v: [c for c in verdicts if verdicts[c] == v] for v in ("met", "open", "over")})


if __name__ == "__main__":
    main()
