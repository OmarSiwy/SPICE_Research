#!/usr/bin/env python3
"""The same waveform on one thread, two and four? One line a deck: a hash of every point for each, and what was counted.

    python3 bits.py <case>[@f|^f],... [name=value ...]        a-timed, factor=held whole_matrix=1 unless a setting says otherwise
"""
import hashlib
import json
import os
import subprocess
import sys

import judge
import long_steps

judge.subprocess.run(["make", "-s", "-C", judge.TESTBED, f"BUILD={os.path.dirname(judge.BINARY)}"], check=True)
settings = sys.argv[2:]
if not any(s.startswith("factor=") for s in settings):
    settings.append("factor=held")
if not any(s.startswith("whole_matrix=") for s in settings):
    settings.append("whole_matrix=1")
different = 0
for name in sys.argv[1].split(","):
    case, seen = long_steps.deck(name), []
    for threads in (1, 2, 4):
        file = os.path.join(judge.DATA, f"bits.{os.getpid()}")
        done = subprocess.run([judge.BINARY, "tran", case, f"data={judge.DATA}", "ideas=a-timed", f"threads={threads}", f"waveform={file}", *settings], capture_output=True, text=True)
        if done.returncode:
            raise SystemExit(f"{case} threads={threads}: {done.stderr[-500:]}")
        with open(file, "rb") as f:
            waveform = hashlib.file_digest(f, "sha256").hexdigest()[:16]
        os.remove(file)
        r = json.loads(done.stdout)
        c, n = r["counts"], r["notes"]
        seen.append((waveform, c["steps"], c["iterations"], c["solves"], n.get("whole_factors", 0), n.get("renewed", 0), n.get("dropped", 0)))
    same = len(set(seen)) == 1
    different += not same
    print(f"{case:24s} {'the same' if same else 'DIFFERENT'}: hash, steps, iterations, directions, whole factors, renewed, dropped {seen[0] if same else seen}", flush=True)
sys.exit(different > 0)
