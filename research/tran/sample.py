#!/usr/bin/env python3
"""What each function of a run costs, one event a run, by perf's samples, user space alone.
    sample.py <event>[:<period>],... <functions' pattern, or .> <command>...
A table: a row a function, a column an event, in millions; the last row is the whole run. CPUS names the cores (taskset)."""
import collections
import os
import re
import subprocess
import sys
import tempfile

PERF = os.environ.get("PERF", "/nix/store/nm6p6j6ic4b8nh1d1wnq4cfy8d56z9r0-perf-linux-7.3.6/bin/perf")


def sampled(event, period, command):
    """Millions of `event` by function in one run of `command`."""
    count = collections.Counter()
    with tempfile.TemporaryDirectory(dir=os.environ.get("TMPDIR", "/dev/shm")) as folder:
        cores = ["taskset", "-c", os.environ["CPUS"]] if "CPUS" in os.environ else []
        done = subprocess.run([PERF, "record", "-q", "-e", event + ":u", "-c", str(period), "-o", folder + "/perf", *cores, *command], capture_output=True, text=True)
        if done.returncode:
            sys.exit(done.stderr[-600:])
        text = subprocess.run([PERF, "report", "-i", folder + "/perf", "--stdio", "-F", "sample,symbol"], capture_output=True, text=True).stdout
    for line in text.split("\n"):
        m = re.match(r"\s*(\d+)\s+\[[.k]\]\s+(.*)", line)
        if m:
            count[re.sub(r"__(func|struct|anon)_\d+", "", m[2]).strip()] += int(m[1]) * period / 1e6
    return count


def main():
    events = [(e.rsplit(":", 1)[0], int(e.rsplit(":", 1)[1])) if ":" in e else (e, 200003) for e in sys.argv[1].split(",")]
    table = {event: sampled(event, period, sys.argv[3:]) for event, period in events}
    names = [event.split(".")[-1][-16:] for event, _ in events]
    print(" ".join(f"{name:>16}" for name in names))
    first = table[events[0][0]]
    shown = [f for f, _ in first.most_common() if re.search(sys.argv[2], f)][: int(os.environ.get("TOP", "25"))]
    for f in shown:
        print(" ".join(f"{table[event][f]:16.1f}" for event, _ in events), "", f[:70])
    print(" ".join(f"{sum(table[event].values()):16.1f}" for event, _ in events), " all")


if __name__ == "__main__":
    main()
