#!/usr/bin/env python3
"""Asks ngspice for the value of every expression in the test "expressions bind and round as ngspice's formula does"
of src/text/reader/expression.zig, and prints those where it differs from the test.

Usage: python3 -I expressions.py <ngspice>. Exits 1 when one differs that is not in `OURS`.
"""
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
# Where the reader goes its own way.
OURS = {
    "{agauss(5,1,3)}": "ngspice draws at random, the reader gives the nominal value",
    "k * 2": "ngspice wants braces around blanks",
    "{temper}": "ngspice knows it only in a source's or a device's expression",
}


def main():
    text = open(os.path.join(HERE, "..", "..", "src", "text", "reader", "expression.zig")).read()
    text = text.split('formula does" {')[1].split("};")[0]
    cases = [(json_text.encode().decode("unicode_escape"), float(worth)) for json_text, worth in re.findall(r'\.\{ "((?:[^"\\]|\\.)*)", (-?[\d.e-]+) \}', text)]
    failed = 0
    for written, worth in cases:
        deck = f"t\n.param x={written}\n.param k = 3\n.func twice(a) {{2*a}}\n.func sum(a,b) {{a+b}}\n.param later={{k+4}}\nv1 a 0 {{x}}\nr1 a 0 1\n"
        deck += ".control\nset numdgt=15\nop\nprint v(a)\nquit\n.endc\n.end\n"
        with tempfile.TemporaryDirectory() as work:
            path = os.path.join(work, "deck.cir")
            open(path, "w").write(deck)
            done = subprocess.run([sys.argv[1], "-b", path], capture_output=True, text=True, errors="replace", cwd=work)
        found = re.search(r"^v\(a\) = (\S+)", done.stdout, re.M)
        told = float(found[1]) if found else None
        if told is None or abs(told - worth) > 1e-12 * abs(worth):
            failed += written not in OURS
            print(f"{written!r}: ngspice {told}, the test {worth}{', ' + OURS[written] if written in OURS else ''}")
    print(f"{len(cases)} expressions, {failed} differ")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
