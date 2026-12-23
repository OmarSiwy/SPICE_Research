#!/usr/bin/env python3
"""Is a second worker ever a loss? Two builds of the core on one and on two
real cores, in turns on one machine: the check of DECISIONS KR5.

Usage (from this directory; `runner.sh workers` prepares a runner of GitHub's):
    python3 -I workers.py <old vs-driver> <new vs-driver> [rounds=7] [slow=3] [name=value ...] <case>...
    # cases: those of fastest.py; name=value: pins both builds get
    # rounds: how often a case runs in each way, slow: rounds of a deck in use (*_use)

A round runs a case in four ways, beginning with another one each time: old and
new, each on one worker and on two, every process held to as many real cores as
it has workers. The time is the core's own of its whole run (planning, operating
point and transient), from the release build. A ratio is of two runs of the same
round; its median over the rounds is what KR5's line reads. The threads the plan
chose stand beside it, and whether all four gave the same bytes.
"""
import os
import statistics
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)  # `-I` leaves the script's own folder out
sys.dont_write_bytecode = True
import compare  # noqa: E402
import fastest  # noqa: E402

MOST = 1.02


def ratios(took, over, under):
    pairs = [a / b for a, b in zip(took[over], took[under])]
    return statistics.median(pairs), min(pairs), max(pairs)


def threads_of(answers):
    """The threads the plan of a run names, as its text says them."""
    return next((line.split()[1] for line in answers["plan"] if line.split()[:1] == ["threads"]), "?")


def main():
    names = [a for a in sys.argv[3:] if "=" not in a]
    settings = dict(a.split("=", 1) for a in sys.argv[3:] if "=" in a)
    if not names:
        sys.stderr.write(__doc__)
        return 2
    rounds, slow = int(settings.pop("rounds", 7)), int(settings.pop("slow", 3))
    pins = tuple(f"{k}={v}" for k, v in settings.items())
    compare.DRIVER = {"old": sys.argv[1], "new": sys.argv[2]}
    places = fastest.real_cores()
    if len(places) < 2:
        raise SystemExit("one real core here, two are needed")
    print(f"{compare.machine()['cpu']}, {len(places)} real cores; load {os.getloadavg()[0]:.2f}; pins: {' '.join(pins) or 'none'}")
    print("| Case | Rounds | Old on 1, ms | Old on 2 | New on 1 | New on 2 | Threads new chose on 2 | New 2 over new 1 (least to most) | New 2 over old 2 | Old 2 over old 1 | Bytes | KR5 |\n|" + "---|" * 12, flush=True)
    ways, missed = [("old", 1), ("old", 2), ("new", 1), ("new", 2)], []
    for name in names:
        circuit = fastest.Layout(name) if name in fastest.LAYOUTS else fastest.Circuit(name)
        took, last = {way: [] for way in ways}, {}
        count = slow if name.endswith("_use") else rounds
        with tempfile.TemporaryDirectory() as work:
            for k in range(count):
                for step in range(len(ways)):
                    way = ways[(step + k) % len(ways)]
                    last[way] = fastest.run_core(circuit, places[:way[1]], work, way[0], pins)
                    took[way].append(last[way]["run_ns"][0] / 1e6)
        second, against, before = ratios(took, ("new", 2), ("new", 1)), ratios(took, ("new", 2), ("old", 2)), ratios(took, ("old", 2), ("old", 1))
        same = all(last[way]["rows"] == last["old", 1]["rows"] for way in ways)
        kept = circuit.transistors < 9000 and name not in fastest.LAYOUTS or against[0] <= MOST
        good = second[0] <= MOST and kept and same
        missed += [] if good else [name]
        cells = [f"{statistics.median(took[way]):,.1f}" for way in ways]
        print(f"| `{name}` | {count} | " + " | ".join(cells) + f" | {threads_of(last['new', 2])} | {second[0]:.3f} ({second[1]:.3f} to {second[2]:.3f}) |"
              f" {against[0]:.3f} ({against[1]:.3f} to {against[2]:.3f}) | {before[0]:.3f} | {'equal' if same else 'DIFFER'} | {'holds' if good else 'MISSED'} |", flush=True)
    print(f"\nKR5: {'holds in every case' if not missed else 'missed on ' + ', '.join(missed)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
