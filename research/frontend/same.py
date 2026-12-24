#!/usr/bin/env python3
"""The circuits of research/vs-ngspice/compare.py, each written twice, as its ngspice deck and as the core's
dump, and read by both readers: the two must be one circuit, bit for bit.

Usage: python3 -I same.py <frontend-driver> [<case>...]
The dump's numbers are first put through ngspice's own arithmetic (`evaluate`, `spicelib/parser/inpeval.c`),
which is not correctly rounded and which the netlist reader follows; its nodes and cards are listed in the order
the deck first names them. Neither changes the circuit. Exits 1 when a case differs.
"""
import importlib.util
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True


def compare_module():
    folder = os.path.join(HERE, "..", "vs-ngspice")
    sys.path.insert(0, folder)
    spec = importlib.util.spec_from_file_location("compare", os.path.join(folder, "compare.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def evaluate(token):
    """`INPevaluate` on a number `repr` wrote: digits gathered in a double, times a power of ten."""
    sign, digits, fraction, exponent = re.fullmatch(r"([+-]?)(\d+)(?:\.(\d*))?(?:e([+-]?\d+))?", token).groups()
    mantissa = 0.0
    for digit in digits + (fraction or ""):
        mantissa = 10 * mantissa + ord(digit) - ord("0")
    power = int(exponent or 0) - len(fraction or "")
    value = mantissa if power == 0 else mantissa * pow(10.0, power)
    return -value if sign == "-" else value


def ordered(dump, multiplier):
    """The dump with its nodes and cards by first use and its numbers as ngspice reads them."""
    nodes, cards, elements = {}, {}, []
    for line in dump.splitlines():
        words = line.split()
        if words[0] == "node":
            continue
        numbers = {"vdc": 3, "vpulse": 3, "r": 3, "c": 3, "l": 3, "nodeset": 2, "tran": 1, "ac": 3, "dc": 2}.get(words[0])
        if words[0] == "card":
            fields = [f"{f.split('=')[0]}={evaluate(f.split('=')[1])!r}" if "=" in f else f for f in words[4:]]
            cards[words[1]] = " ".join(words[:4] + fields)
            continue
        if numbers:
            words[numbers:] = [repr(evaluate(w)) if re.match(r"[-+.\d]", w) else w for w in words[numbers:]]
        elements.append(words)
    used = []
    for words in elements:
        named = {"vdc": words[1:3], "vpulse": words[1:3], "r": words[1:3], "c": words[1:3], "l": words[1:3], "m": words[2:6]}.get(words[0], [])
        for name in named:
            if name != "0":
                nodes[name] = True
        if words[0] == "m" and words[1] not in used:
            used.append(words[1])
    return "\n".join([f"node {n}" for n in nodes] + [cards[c] for c in used] + [" ".join(w) for w in elements]) + "\n"


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    compare = compare_module()
    wanted = sys.argv[2:] or list(compare.CASES)
    failed = 0
    with tempfile.TemporaryDirectory() as work:
        for name in wanted:
            description = compare.CASES[name]()
            description.watch = []
            deck = os.path.join(work, "deck.cir")
            text = description.ngspice_deck("unused")
            kind = description.analysis
            # The deck asks in its control block; the reader wants the card.
            asked = {"op": ".op", "tran": ".tran", "dc": ".dc", "ac": ".ac dec"}[kind[0]] + "".join(f" {v!r}" if not isinstance(v, str) else f" {v}" for v in (kind[1:] if kind[0] != "ac" else kind[2:]))
            open(deck, "w").write(text.replace(".end\n", asked + "\n.end\n") if text.endswith(".end\n") else text + asked + "\n")
            dump = os.path.join(work, "dump.txt")
            open(dump, "w").write(ordered(description.core_text(), description.multiplier))
            done = subprocess.run([sys.argv[1], deck, f"same={dump}"], capture_output=True, text=True)
            verdict = (done.stdout + done.stderr).strip().splitlines()
            good = done.returncode == 0 and any(line.startswith("SAME") for line in verdict)
            failed += not good
            print(f"{'same' if good else 'DIFFERS'}  {name}  {'' if good else ' | '.join(verdict[-6:])}", flush=True)
    raise SystemExit(1 if failed else 0)


if __name__ == "__main__":
    main()
