#!/usr/bin/env python3
"""Makes cases of this batch that the testbed's own list lacks: python3 ../campaign/card/own.py logic_10k tran_chain_10k"""
import json, os, sys
sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "testbed"))
import cases  # noqa: E402
cases.RECORD = os.path.join(HERE, "cases.json")
for name in sys.argv[1:]:
    cases.make(name, False, json.load(open(cases.RECORD)) if os.path.exists(cases.RECORD) else {})
