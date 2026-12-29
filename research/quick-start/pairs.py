#!/usr/bin/env python3
"""Operating points two ways: pairs.py <out.tsv> <programs A>[,QS_NAME=value]... <programs B>[,QS_NAME=value]... <deck>...
Each arm is a folder of programs built with trial.patch and the switches it runs with. Runs the first operating point of every deck under both, one thread
(vs-driver on a .txt, circuit-spice on every other), and writes a row a deck: how many unknowns, iterations by rung, undecided cells and instructions of
either arm, the farthest a voltage lies apart, and how many nodes are over 1 mV and over a tenth of the largest voltage apart: those stand in another state."""
import concurrent.futures
import os
import re
import subprocess
import sys
import tempfile

PERF = "/nix/store/nm6p6j6ic4b8nh1d1wnq4cfy8d56z9r0-perf-linux-7.3.6/bin/perf"
LIMIT = float(os.environ.get("LIMIT", "200"))


def run(arm, deck):
    programs, *switches = arm.split(",")
    with tempfile.TemporaryDirectory() as room:
        count = os.path.join(room, "count")
        command = [f"{programs}/bin/vs-driver", os.path.abspath(deck), os.path.join(room, "o"), "workers=1", "repeats=1"] if deck.endswith(".txt") else [f"{programs}/bin/circuit-spice", os.path.abspath(deck), "threads=1"]
        environment = {**os.environ, "QS_TRACE": "1", "QS_OP": "1", "QS_POINT": "1", **dict(word.split("=", 1) for word in switches)}
        with open(os.path.join(room, "said"), "w+", errors="replace") as said:
            try:
                ended = subprocess.run(["bash", "-c", 'ulimit -v 14000000; exec "$@"', "bash", PERF, "stat", "-x,", "-e", "instructions:u", "-o", count, *command], cwd=room, env=environment, stdout=said, stderr=said, timeout=LIMIT)
            except subprocess.TimeoutExpired:
                return {"why": "over the limit"}
            said.seek(0)
            found = {"why": f"exit {ended.returncode}", "volts": [], "graph": "", "left": ""}
            for line in said:
                if line.startswith("QP "):
                    _, _, is_voltage, value = line.split()
                    if is_voltage == "1":
                        found["volts"].append(float(value))
                elif line.startswith("QS graph"):
                    found["graph"] = re.search(r"largest=(\d+)", line)[1]
                elif line.startswith("QS waves"):
                    found["left"] = re.search(r"left = (\d+)", line)[1]
                elif line.startswith("QS end"):
                    found["on"] = line.split()[3]
                    found["undecided"] = re.search(r"undecided=(\d+)", line)[1]
                    found["rungs"] = [int(v) for v in re.search(r"\{ ?([\d, ]+?) ?\}", line)[1].split(",")]
        counted = re.search(r"^(\d+),", open(count).read(), re.M) if os.path.exists(count) else None
        found["instructions"] = int(counted[1]) if counted else 0
    return found


def pair(deck):
    a, b = (run(arm, deck) for arm in arms)
    name = "/".join(deck.split("/")[-2:])
    if "rungs" not in a and "rungs" not in b:
        return (name, f"no point: {a['why']}; {b['why']}")
    row = [name, len(a.get("volts") or b.get("volts"))]
    for found in (a, b):
        row += [found["graph"], found["left"], found["on"], " ".join(map(str, found["rungs"])), sum(found["rungs"]), found["undecided"], found["instructions"]] if "rungs" in found else ["", "", found["why"], "", "", "", ""]
    if "rungs" in a and "rungs" in b and len(a["volts"]) == len(b["volts"]):
        apart = [abs(p - q) for p, q in zip(a["volts"], b["volts"])]
        top = max(map(abs, a["volts"]), default=0)
        row += [f"{max(apart, default=0):.2e}", sum(d > 1e-3 for d in apart), sum(d > 0.1 * top for d in apart), f"{b['instructions'] / max(a['instructions'], 1):.3f}"]
    return row


if __name__ == "__main__":
    out, *arms = sys.argv[1:4]
    with concurrent.futures.ThreadPoolExecutor(int(os.environ.get("AT_ONCE", "6"))) as crew, open(out, "w") as file:
        print(*"deck nodes".split(), *(f"{word}_{arm}" for arm in "ab" for word in "largest left on rungs iterations undecided instructions".split()), *"apart over_1mV elsewhere ratio".split(), sep="\t", file=file)
        for row in crew.map(pair, sys.argv[4:]):
            print(*row, sep="\t", file=file, flush=True)
