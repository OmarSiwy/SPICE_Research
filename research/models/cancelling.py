#!/usr/bin/env python3
"""Smoothed maxima behind an exponential: 0.5 * (x + sqrt(x * x + d)) with an x that an exponential feeds.

Usage: python3 -I research/models/cancelling.py <model.va>...

Where x is far below zero the value is right, d / (4 |x|), but the derivative VerA writes is 0.5 * x' + 0.5 * x * x' / sqrt(...), two terms that
cancel to a rounding of x'. With an x' of e^30 that rounding is a slope of its own (docs/DECISIONS.md M14). This finds the shape by text: every
sqrt(x * x + ...), and x followed back through the assignments that reach it, at most six deep, to an exponential. A logarithm ends the way:
the slope of ln(1 + exp(x)) is bounded. A line is a question: whether the exponential can grow large while x is below zero is read by eye.
Out: file, line, the root, and the way to the exponential."""
import re
import sys

ASSIGNED = re.compile(r"(?<![=<>!\w])(\w+)\s*=(?!=)\s*([^;]*);")
ROOT = re.compile(r"sqrt\(\s*(\w+)\s*\*\s*\1\s*[-+]")
EXPONENTIAL = re.compile(r"\b(?:lim)?exp\w*\s*\(|\bDEXP\w*\(|`\w*EXP\w*\s*\(|\bpow\s*\(|\*\*|\b(?:sinh|cosh)\s*\(", re.I)
LOGARITHM = re.compile(r"\b(?:ln|log|lln)\s*\(")
DEEP, BACK, ARMS = 6, 400, 12  # and how many lines before the nearest assignment another arm of its branch may stand


def way(name, line, rows, depth, seen):
    """The assignments from `name` as it stands at `line` back to an exponential, or None."""
    if depth == 0 or name in seen:
        return None
    before = [row for row in rows if line - BACK <= row[0] < line and row[1] == name]
    for at, what, text in [row for row in reversed(before) if row[0] >= before[-1][0] - ARMS]:
        if LOGARITHM.search(text):
            continue
        if EXPONENTIAL.search(text):
            return [f"{at}: {what} = {' '.join(text.split())[:90]}"]
        for other in dict.fromkeys(re.findall(r"[A-Za-z_]\w*", text)):
            further = way(other, at, rows, depth - 1, seen | {name})
            if further:
                return [f"{at}: {what} = {' '.join(text.split())[:90]}", *further]
    return None


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    for path in sys.argv[1:]:
        text = open(path, encoding="latin-1").read()
        text = re.sub(r"/\*.*?\*/", lambda found: "\n" * found[0].count("\n"), text, flags=re.S)
        text = re.sub(r"//[^\n]*", "", text)
        rows = [(text.count("\n", 0, found.start()) + 1, found[1], found[2]) for found in ASSIGNED.finditer(text) if "%" not in found[2]]
        roots = list(ROOT.finditer(text))
        hits = 0
        for root in roots:
            line = text.count("\n", 0, root.start()) + 1
            chain = way(root[1], line, rows, DEEP, frozenset())
            if chain:
                hits += 1
                print(f"{path.split('/')[-1]}:{line}: {root[0]} <- " + " <- ".join(chain))
        print(f"{path.split('/')[-1]}: {len(roots)} smoothed, {hits} behind an exponential")


main()
