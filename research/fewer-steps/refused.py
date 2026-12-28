#!/usr/bin/env python3
"""How many steps of the coverage table's transients are refused, at the defaults. Decks marked held out are not opened: they are left out here.

    python3 refused.py <out.jsonl>      runs them on one thread, then prints; $JOBS side by side
"""
import csv
import json
import multiprocessing
import os
import re
import subprocess
import sys
import tempfile

import front

TABLE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../coverage/table.tsv")


def one(name):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
        try:
            subprocess.run([front.DRIVER, f"{front.C}{name}.tran.txt", work + "/a", "workers=1", "repeats=1"], capture_output=True, timeout=150)
            text = open(work + "/a").read(1 << 16)
            counts = [int(v) for v in re.search(r"^steps accepted (\d+) rejected (\d+) iterations (\d+)", text, re.M).groups()]
            return {"circuit": name, "status": re.search(r"^status (.*)$", text, re.M)[1], "counts": counts}
        except (subprocess.TimeoutExpired, OSError, TypeError) as why:
            return {"circuit": name, "status": type(why).__name__}


if __name__ == "__main__":
    if not os.path.exists(sys.argv[1]):
        rows = csv.DictReader((line for line in open(TABLE) if line[0] != "#"), delimiter="\t")
        names = [r["circuit"] for r in rows if r["analysis"] == "tran" and not r["held out"].strip() and os.path.exists(f"{front.C}{r['circuit']}.tran.txt")]
        with multiprocessing.Pool(front.JOBS) as pool, open(sys.argv[1], "w") as file:
            for row in pool.imap_unordered(one, names, 1):
                file.write(json.dumps(row) + "\n")
                file.flush()
    rows = [json.loads(line) for line in open(sys.argv[1])]
    good = [r for r in rows if r["status"] == "complete"]
    share = {r["circuit"]: r["counts"][1] / (r["counts"][0] + r["counts"][1]) for r in good}
    print(f"{len(rows)} transients, {len(good)} complete; without an answer: " + ", ".join(f"{r['circuit']} {r['status']}" for r in rows if r["status"] != "complete"))
    for least in (0, .01, .05, .1, .2):
        print(f"refused over {least:.0%} of the steps tried: {sum(v > least for v in share.values())}")
    print("the most:", ", ".join(f"{n} {v:.0%}" for n, v in sorted(share.items(), key=lambda p: -p[1])[:24]))
