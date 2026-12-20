#!/usr/bin/env python3
"""Sums the step durations of a `zig build ... --summary all` log: the log
in; per kind of step (compile test, run test, compile obj, other) the count
and the summed duration, and the ten longest steps, out. Zig prints a
duration under a second in ms and above it rounded to whole seconds, so
each sum carries up to half a second of error per step of a second or more.
Usage: python3 -I summary_times.py LOG
"""
import re
import sys

LINE = re.compile(r"[+|` -]*((?:compile|run|install|WriteFile|options)\b[^\n]*?)\s(success|cached|failure)?\s*(?:\d+ pass \(\d+ total\) )?(\d+(?:\.\d+)?)(ms|us|ns|s|m) MaxRSS")
UNIT = {"ns": 1e-9, "us": 1e-6, "ms": 1e-3, "s": 1.0, "m": 60.0}


def main():
    text = open(sys.argv[1], encoding="utf-8").read()
    steps = {}
    for match in LINE.finditer(text):
        name, _, value, unit = match.groups()
        steps[name.strip()] = float(value) * UNIT[unit]
    kinds = {}
    for name, seconds in steps.items():
        kind = " ".join(name.split()[:2])
        count, total = kinds.get(kind, (0, 0.0))
        kinds[kind] = (count + 1, total + seconds)
    for kind, (count, total) in sorted(kinds.items(), key=lambda item: -item[1][1]):
        print(f"{kind}\t{count}\t{total:.1f}")
    print("--- longest")
    for name, seconds in sorted(steps.items(), key=lambda item: -item[1])[:12]:
        print(f"{seconds:.2f}\t{name}")


if __name__ == "__main__":
    main()
