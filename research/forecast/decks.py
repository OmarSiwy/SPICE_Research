#!/usr/bin/env python3
"""decks.py <from> <to> <name>...: copies of ngspice decks whose control block asks for one `tran`, with that line as a card."""
import os
import re
import sys

source, target, names = sys.argv[1], sys.argv[2], sys.argv[3:]
os.makedirs(target, exist_ok=True)
for name in names:
    lines = open(os.path.join(source, name + ".cir"), errors="replace").read().split("\n")
    low = [line.strip().lower() for line in lines]
    if ".control" in low:
        first, last = low.index(".control"), low.index(".endc")
        asked = [line.strip() for line in lines[first + 1:last] if re.match(r"\s*tran\b", line, re.I)]
        assert len(asked) == 1, (name, asked)
        lines[first:last + 1] = ["." + asked[0]]
    with open(os.path.join(target, name + ".cir"), "w") as handle:
        handle.write("\n".join(lines))
