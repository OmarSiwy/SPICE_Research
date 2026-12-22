#!/usr/bin/env python3
"""The 10,000-transistor decks of research/vs-ngspice as cases of the testbed, with ngspice's own run and the fine one.

    python3 large.py logic_10k ...
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
os.environ["TESTBED_DATA"] = os.environ.get("MATRIX_DATA", "/home/claude/work/testbed-data-matrix")
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "..", "testbed"))
import cases  # noqa: E402

cases.RECORD = os.path.join(HERE, "logs", "large.json")
for name in sys.argv[1:]:
    cases.make(name, False, cases.json.load(open(cases.RECORD)) if os.path.exists(cases.RECORD) else {})
