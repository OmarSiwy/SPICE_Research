#!/usr/bin/env python3
"""What a circuit is told on a first day, no run logged, against what its run took (DECISIONS FC14).

    first_day.py run <dumps|netlists> <program> <store> <folder of decks> <names file> <out> [turns]
    first_day.py table <out> [each]

`dumps` runs `circuit-core run --json` on `<name>.txt`. `netlists` runs a `circuit-spice` that `judge.sh` patched to
say what it told and what the spine took, on `<name>.cir`, with `store` its XDG_DATA_HOME. One process at a time, on one
thread and on four, `turns` passes over all names, so a circuit's turns lie apart. A run over 60 s is cut off, and one
that stops is not judged; `table` names both. It takes the median of the turns.
"""
import json
import os
import re
import statistics as st
import subprocess
import sys

CUT = 60


def dump(program, store, deck, threads):
    log = os.path.join(store, "runs.log")
    if os.path.exists(log):
        os.remove(log)
    r = subprocess.run([program, "run", deck + ".txt", f"store={store}", f"threads={threads}", "--json"], capture_output=True, text=True, timeout=CUT)
    return json.loads(r.stdout) if r.stdout.startswith("{") else {"error": (r.stderr or r.stdout)[-200:]}


def netlist(program, store, deck, threads):
    r = subprocess.run([program, deck + ".cir", "out=/dev/null", f"threads={threads}"], capture_output=True, text=True, timeout=CUT, env={**os.environ, "XDG_DATA_HOME": store})
    told = re.search(r"^TOLD (\S+) (\S+) (\S+) \d+ (\d+) (\S+)", r.stderr, re.M)
    took = re.search(r"^TOOK (\d+) (\S+) steps (\d+) (\d+) iterations (\d+) evaluated (\d+)", r.stderr, re.M)
    if not told or not took or took[2] != "complete":
        return {"error": "status " + took[2] if took else (r.stderr or r.stdout)[-200:]}
    low, middle, high = (float(told[k]) for k in (1, 2, 3))
    return {"told_seconds": {"low": low, "middle": middle, "high": high}, "calibration": told[5], "taken_seconds": int(took[1]) * 1e-9,
            "steps": int(took[3]) + int(took[4]), "iterations": int(took[5]), "evaluated": int(took[6]), "rounds_told": re.findall(r"^ROUNDS (.*)$", r.stderr, re.M),
            "regions": {k: int(v) for k, v in re.findall(r"^REGION (\S+) (\d+)", r.stderr, re.M)}}


def run(way, program, store, folder, names, out, turns="3"):
    names = open(names).read().split()
    with open(out, "w") as f:
        for turn in range(int(turns)):
            for name in names:
                for threads in (1, 4):
                    try:
                        said = {"dumps": dump, "netlists": netlist}[way](program, store, os.path.join(folder, name), threads)
                    except subprocess.TimeoutExpired:
                        said = {"error": f"over {CUT} s"}
                    f.write(json.dumps({"circuit": name, "turn": turn, **said, "threads": threads}) + "\n")
                    f.flush()


def table(out, each=None):
    runs = {}
    for line in open(out):
        r = json.loads(line)
        runs.setdefault((r["circuit"], r["threads"]), []).append(r)
    lost = {k: v[0]["error"].strip().splitlines()[-1][:60] for k, v in runs.items() if any("error" in r for r in v)}
    rows = []
    for (name, threads), v in runs.items():
        if (name, threads) in lost:
            continue
        took = st.median(r["taken_seconds"] for r in v)
        told = {k: st.median(r["told_seconds"][k] for r in v) for k in ("low", "middle", "high")}
        rows.append((told["middle"] / took, told["low"] <= took <= told["high"], told["high"] / told["low"], name, threads, took))
    for threads in (1, 4, None):
        q = [r for r in rows if threads in (None, r[4])]
        if not q:
            continue
        ratio = sorted(r[0] for r in q)
        print(f"{threads or 'all'} threads: {len(q)} tellings; told over taken {ratio[0]:.2f} to {ratio[-1]:.2f}, median {st.median(ratio):.2f}; within 1.5 times "
              f"{sum(1 / 1.5 <= x <= 1.5 for x in ratio)} ({sum(1 / 1.5 <= x <= 1.5 for x in ratio) / len(q):.0%}), within 2 {sum(.5 <= x <= 2 for x in ratio)}; "
              f"inside the range {sum(r[1] for r in q)} ({sum(r[1] for r in q) / len(q):.0%}); high over low, median {st.median(r[2] for r in q):.1f}, most {max(r[2] for r in q):.1f}")
    print("not judged:", ", ".join(f"{n} on {t} ({w})" for (n, t), w in sorted(lost.items())) or "none")
    if each:
        for r in sorted(rows):
            print(f"  {r[3]:32} {r[4]} {r[0]:6.2f} of {r[5] * 1e3:9.1f} ms{'' if r[1] else '  OUTSIDE'}")


if __name__ == "__main__":
    {"run": run, "table": table}[sys.argv[1]](*sys.argv[2:])
