#!/usr/bin/env python3
"""The testbed's runner with the 10,000-transistor decks beside the shared cases.

    TESTBED_DATA=<own folder> python3 own.py bound <args>    testbed/bound.py
    TESTBED_DATA=<own folder> python3 own.py <args>          testbed/run.py, any arguments

TESTBED_DATA holds links to the shared data and its own build folder, so that batches do not build into each other.
The big decks and their references are those the `iterations` batch made (research/campaign/iterations/own.py make).
"""
import os
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "testbed"))
import cases  # noqa: E402

GROUPS = {"big": (["tran_chain_10k", "logic_10k"], ["tran_chain_10k", "logic_10k", "sram_10k", "ring_10k", "tran_post_2k"]),
          "gain": (["opamp_loop", "opamp_open", "chain_analog"], ["opamp_loop", "opamp_open", "chain_analog"])}

if __name__ == "__main__":
    cases.GROUPS.update(GROUPS)
    cases.TRANSIENT = cases.TRANSIENT + tuple(GROUPS)
    if sys.argv[1:2] == ["bound"]:
        import bound
        del sys.argv[1]
        sys.exit(bound.main())
    import run
    sys.exit(run.main())
