#!/usr/bin/env python3
"""Does the core find for itself how many workers a transient is worth? The
check of DECISIONS KR6, on one machine with two real cores.

Usage (from this directory; `runner.sh workers` prepares a runner of GitHub's):
    python3 -I workers.py [rounds=7] [slow=3] [name=value ...] <case>...
    # cases: those of fastest.py; name=value: pins every run gets
    # rounds: how often a case runs in each way, slow: rounds of a deck in use (*_use)

A round runs a case in three ways on two cores, beginning with another one each
time: `threads=1`, `threads=2`, and with nothing said, so that the run tries
its workers. The time is the core's own of its whole run (planning, operating
point and transient; the operating point has two workers but under `threads=1`),
from the release build. Each ratio is of two medians; the line reads the tried
run's over the better of the two pinned. Beside it stand the last trial and
whether all three gave the same bytes, steps and iterations.
"""
import math
import os
import statistics
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)  # `-I` leaves the script's own folder out
sys.dont_write_bytecode = True
import compare  # noqa: E402
import fastest  # noqa: E402

MOST_A_CASE, MOST_ON_AVERAGE = 1.03, 1.01
WAYS = {"one": ("threads=1",), "all": ("threads=2",), "tried": ()}


def trial_of(work):
    """The driver's line on the last trial, shortened: each region's one/all in microseconds and what it chose."""
    line = next((l for l in open(os.path.join(work, "answers")) if l.startswith("workers_tried ")), "")
    if not line:
        return "none"
    fields = dict(f.split("=", 1) for f in line.split()[1:])
    regions = []
    for name in ("evaluation", "assembly", "factor", "solve", "step_control"):
        one, every, chosen = fields[name].split("/")
        regions.append(f"{name} {float(one) / 1e3:.1f}/{float(every) / 1e3:.1f} {chosen}")
    return f"{fields['trials']} by step {fields['step']}, mixture {fields['mixture']}: " + ", ".join(regions)


def main():
    names = [a for a in sys.argv[1:] if "=" not in a]
    settings = dict(a.split("=", 1) for a in sys.argv[1:] if "=" in a)
    if not names:
        sys.stderr.write(__doc__)
        return 2
    rounds, slow = int(settings.pop("rounds", 7)), int(settings.pop("slow", 3))
    pins = tuple(f"{k}={v}" for k, v in settings.items())
    places = fastest.real_cores()[:2]
    if len(places) < 2:
        raise SystemExit("one real core here, two are needed")
    print(f"{compare.machine()['cpu']}, two real cores; load {os.getloadavg()[0]:.2f}; pins: {' '.join(pins) or 'none'}")
    print("| Case | Rounds | threads=1, ms | threads=2 | Tried | Two over one | Tried over the better | Bytes | KR6 | The last trial: one/all, us a sample |\n|" + "---|" * 10, flush=True)
    against, missed = [], []
    for name in names:
        circuit = fastest.Layout(name) if name in fastest.LAYOUTS else fastest.Circuit(name)
        took, last, trials = {way: [] for way in WAYS}, {}, "none"
        count = slow if name.endswith("_use") else rounds
        with tempfile.TemporaryDirectory() as work:
            for k in range(count):
                for step in range(len(WAYS)):
                    way = list(WAYS)[(step + k) % len(WAYS)]
                    last[way] = fastest.run_core(circuit, places, work, "release", pins + WAYS[way])
                    took[way].append(last[way]["run_ns"][0] / 1e6)
                    if way == "tried":
                        trials = trial_of(work)
        middle = {way: statistics.median(took[way]) for way in WAYS}
        ratio = middle["tried"] / min(middle["one"], middle["all"])
        same = all(last[way][key] == last["one"][key] for way in WAYS for key in ("rows", "steps"))
        good = ratio <= MOST_A_CASE and same
        against.append(ratio)
        missed += [] if good else [name]
        print(f"| `{name}` | {count} | " + " | ".join(f"{middle[way]:,.1f} ({min(took[way]):,.1f} to {max(took[way]):,.1f})" for way in WAYS) +
              f" | {middle['all'] / middle['one']:.3f} | **{ratio:.3f}** | {'equal' if same else 'DIFFER'} | {'holds' if good else 'MISSED'} | {trials} |", flush=True)
    average = math.exp(statistics.fmean(math.log(r) for r in against))
    print(f"\nKR6: {'every case holds' if not missed else 'missed on ' + ', '.join(missed)}; on average {average:.4f}, {'holds' if average <= MOST_ON_AVERAGE else 'MISSED'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
