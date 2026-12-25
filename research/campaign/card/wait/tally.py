#!/usr/bin/env python3
"""Applications, rounds and inverses made of runs logged by `trial=rounds`: tally.py <log>...
An inverse is counted by the bits of those in use, afresh after each renewal, whose rule (`loop.zig`) is followed here."""
import sys

RENEW, PRICE = 25, 200
for path in sys.argv[1:]:
    solves, spent, seen, made, applications, rounds, renewals = 0, PRICE, 0, 0, 0, 0, 0
    for line in open(path, errors="replace"):
        if not line.startswith("R "): continue
        word = line.split()
        used, seen = int(word[4]), seen | int(word[3])
        applications += used; rounds += 1; solves += 1; spent += used
        if used > RENEW and used * solves > spent:
            made += seen.bit_count(); renewals += 1
            solves, spent, seen = 0, PRICE, 0
    print(f"{path}: {applications} applications, {rounds} rounds, {made + seen.bit_count()} inverses, {renewals} renewals")
