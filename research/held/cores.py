#!/usr/bin/env python3
"""The held factor on one worker and on more, each on a real core of its own, beside the program before.

    cores.py <driver with probe> <driver before, with probe> repeats=<n> workers=1,2 decks=<folder> [with=<pin>,...] <case>...

Runs go in turns; the factor and solve regions are the caller's wall time. Says what the machine is, whether the answers
have the same bits on every number of workers, and medians of the pairs: before over one worker, one worker over more."""
import math
import os
import statistics
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
import pairs  # noqa: E402

compare = pairs.runs.compare


def real_cores():
    """One processor of every core, then the others."""
    first, later, seen = [], [], set()
    for cpu in sorted(os.sched_getaffinity(0)):
        at = f"/sys/devices/system/cpu/cpu{cpu}/topology/thread_siblings_list"
        core = open(at).read().strip() if os.path.exists(at) else str(cpu)
        (later if core in seen else first).append(cpu)
        seen.add(core)
    return first, later


def run(driver, case, work, workers, pins):
    first, later = real_cores()
    answers = os.path.join(work, "answers")
    cpus = ",".join(str(c) for c in (first + later)[:workers])
    done = subprocess.run(["taskset", "-c", cpus, driver, pairs.runs.write(case, work), answers, f"workers={workers}", "repeats=1", *pins], capture_output=True, text=True, check=False)
    if done.returncode:
        raise SystemExit(f"{case} on {workers}: {done.stderr[-2000:]}")
    with open(answers) as handle:
        return compare.parse_core(handle.read())


def spread(values):
    quarter = statistics.quantiles(values, n=4) if len(values) > 1 else [values[0]] * 3
    return f"{quarter[1]:.3f} ({quarter[0]:.3f} to {quarter[2]:.3f})"


def main():
    words = [w for w in sys.argv[1:] if "=" not in w]
    options = dict(w.split("=", 1) for w in sys.argv[1:] if "=" in w)
    now, before, cases = words[0], words[1], words[2:]
    pairs.take_decks(options.get("decks"))
    teams = [int(w) for w in options.get("workers", "1,2").split(",")]
    pins = tuple(p for p in options.get("with", "").split(",") if p)
    model = next(line.split(":", 1)[1].strip() for line in open("/proc/cpuinfo") if line.startswith("model name"))
    print(f"{model}; {len(real_cores()[0])} real cores; load {os.getloadavg()[0]:.2f}", flush=True)
    for case in cases:
        took, answers = {}, {}
        with tempfile.TemporaryDirectory() as work:
            for k in range(int(options.get("repeats", 7))):
                turns = [("before", before, 1)] + [(f"{t}", now, t) for t in teams]
                for name, driver, team in turns if k % 2 else turns[::-1]:
                    out = run(driver, case, work, team, pins)
                    region = {n: out["regions"].get(n, [0, 0, 0])[2] / 1e6 for n in pairs.SHOWN}
                    region["both"] = region["factor"] + region["solve"]
                    region["run"] = out["run_ns"][0] / 1e6
                    took.setdefault(name, []).append(region)
                    if name != "before":
                        chosen = pairs.linear(out)
                        answers.setdefault(name, (out["rows"], out["steps"]))
                    else:
                        older = out["rows"], out["steps"]
        same = all(a == answers[str(teams[0])] for a in answers.values())
        failed = "" if same else "  <-- BITS DIFFER"
        print(f"{case}: the bits of the program before are {'the same' if older == answers[str(teams[0])] else 'others'}")
        print(f"{case}: {chosen}; bits on {options.get('workers', '1,2')} workers {'equal' if same else 'DIFFER'}{failed}")
        for name, rows in took.items():
            print("  " + f"{name:>6s}: " + ", ".join(f"{n} {statistics.median(r[n] for r in rows):.1f}" for n in rows[0]) + " ms")
        for one, other in [("before", str(teams[0]))] + [(str(teams[0]), str(t)) for t in teams[1:]]:
            for n in ("factor", "solve", "both", "run"):
                print(f"  {one} over {other}, {n}: {spread([p[n] / q[n] if q[n] else math.nan for p, q in zip(took[one], took[other])])}", flush=True)


if __name__ == "__main__":
    main()
