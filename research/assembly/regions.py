#!/usr/bin/env python3
"""Two probed builds of the core back to back, region by region: many pairs of whole runs, the ratio of each pair.

    regions.py <pairs> <workers>[,<workers>...] <old vs-driver> <new vs-driver> <region>[,<region>...] <description>... [<plan field>=<value>...]

A region may be a sum, assemble+evaluate. The descriptions are those `runs.py decks` writes; a pin such as bypass=budget goes to both builds. After each region stand the medians, the median of the pairs' ratios with
its quartiles, and the ratio of the least; with several worker counts, what each build gains on them over the first.
The order turns from pair to pair. A build whose answers, steps or iterations are not the other's to the last digit, at
any worker count, is named. Under timed.sh at home; on a runner cores.sh, whose times are indicative.
"""
import hashlib
import os
import statistics
import subprocess
import sys
import tempfile


def run(driver, description, workers, pins):
    """The milliseconds of every region, and a digest of what the run answered."""
    with tempfile.TemporaryDirectory() as work:
        answers = os.path.join(work, "answers")
        done = subprocess.run([driver, description, answers, f"workers={workers}", "repeats=1", *pins], capture_output=True, text=True, check=False)
        if done.returncode:
            raise SystemExit(f"{driver} {description}: {done.stderr[-1500:]}")
        took, said, results = {}, [], False
        with open(answers, encoding="ascii") as handle:
            for line in handle:
                words = line.split()
                if words[0] == "region":
                    took[words[1]] = int(words[4]) / 1e6
                elif words[0] == "run_ns":
                    took["run"] = int(words[1]) / 1e6
                results = (results or words[0] == "result") and words[0] != "ledger_row"
                if results or words[0] in ("status", "steps", "iterations"):
                    said.append(line)
        return took, hashlib.sha256("".join(said).encode()).hexdigest()


def main():
    if len(sys.argv) < 7:
        sys.stderr.write(__doc__)
        return 2
    pairs, counts, builds, regions = int(sys.argv[1]), sys.argv[2].split(","), sys.argv[3:5], sys.argv[5].split(",")
    print("load", open("/proc/loadavg", encoding="ascii").read().strip(), flush=True)
    pins = [word for word in sys.argv[6:] if "=" in word]
    for description in (word for word in sys.argv[6:] if "=" not in word):
        took, digests = {}, set()
        for k in range(pairs):
            for workers in counts:
                for which in ((0, 1) if k % 2 else (1, 0)):
                    row, digest = run(builds[which], description, workers, pins)
                    digests.add(digest)
                    for region in regions:
                        took.setdefault((region, workers, which), []).append(sum(row.get(part, 0.0) for part in region.split("+")))
        print(f"{os.path.basename(description)}: {'the same bytes' if len(digests) == 1 else 'OTHER ANSWERS'}", flush=True)
        for region in regions:
            for workers in counts:
                old, new = took[region, workers, 0], took[region, workers, 1]
                if not min(old) or not min(new):
                    continue
                ratios = sorted(b / a for a, b in zip(old, new))
                line = (f"  {region}, {workers} worker(s): old {statistics.median(old):.2f}, new {statistics.median(new):.2f} ms; new/old {statistics.median(ratios):.3f}"
                        f" ({ratios[pairs // 4]:.3f} to {ratios[3 * pairs // 4]:.3f}), of the least {min(new) / min(old):.3f}")
                if workers != counts[0]:
                    gain = [statistics.median(a / b for a, b in zip(took[region, counts[0], which], took[region, workers, which])) for which in (0, 1)]
                    line += f"; over {counts[0]}: old {gain[0]:.2f}x, new {gain[1]:.2f}x"
                print(line, flush=True)
    print("load", open("/proc/loadavg", encoding="ascii").read().strip())
    return 0


if __name__ == "__main__":
    sys.exit(main())
