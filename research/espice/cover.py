#!/usr/bin/env python3
"""ESpice and our core on the circuits of research/coverage (the held out ones are never run here), on one core or several.
Usage: timed.sh python3 -I research/espice/cover.py <espice> <label> [workers=1] [backend=cpu] [seconds=280] [<name>...]
       python3 -I research/espice/cover.py table <label>...
One record a deck and program goes into $COVERAGE/espice/<label>.<workers>/; a call resumes where the last one stopped and starts
no deck after `seconds`. A label that starts with `core` runs our driver ($DRIVER) in place of ESpice.
Seconds are the best of three (of one past 3 s), of two kinds: `whole` is the process with its start and its reading of the
deck; `run` is building the problem and its analyses, as the core's own build_ns + run_ns. The error is run.py's `apart`:
the worst node's largest and rms distance from ngspice at its most careful, over that node's swing (an operating point: volts).
$COVERAGE_CODE is the folder of research/coverage, beside this one unless set."""
import array
import json
import os
import re
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
CODE = os.environ.get("COVERAGE_CODE", os.path.join(HERE, "..", "coverage"))
sys.dont_write_bytecode = True
sys.path[:0] = [CODE, os.path.join(CODE, "..", "vs-ngspice")]
WORDS, sys.argv[2:] = sys.argv[1:], []  # run.py reads the names from its own arguments
import run  # noqa: E402

OUT, LIMIT = os.path.join(run.ROOT, "espice"), 200
run.LIMIT = LIMIT  # both programs stop at the same time
HELD = {c["name"] for c in run.CIRCUITS if "holdout" in c["held out"]}


def reaches_end(d, rows):
    return bool(rows) and (d.analysis[0] != "tran" or rows[-1][0] > 0.999 * d.analysis[2])


def deck_text(d):
    """The deck as ESpice reads it: ngspice's own text, its .control block turned into cards."""
    text, block = re.subn(r"(?ms)^\.control\n(.*?)^\.endc\n", "", d.ngspice_text("x")), re.search(r"(?ms)^\.control\n(.*?)^\.endc\n", d.ngspice_text("x"))[1]
    text = re.sub(r"(?m)^\.(options acct|end)\s*$\n?", "", text[0])
    cards = ["." + line for line in block.splitlines() if re.match(r"(tran|ac|dc|noise|op)\b", line)]
    saves = [] if d.analysis[0] == "noise" else [".save " + " ".join(f"v({n})" for n in d.watch[k:k + 20]) for k in range(0, len(d.watch), 20)]
    return "\n".join([text.rstrip(), *cards, *saves, ".end"]) + "\n"


def raw(path, d):
    """The rows of an ngspice binary raw file in run.py's order: the scale, then each watched node (its real and imaginary part)."""
    data, at = open(path, "rb").read(), 0
    while at < len(data):
        cut = data.index(b"Binary:\n", at)
        head = data[at:cut].decode()
        columns, points = int(re.search(r"No. Variables: *(\d+)", head)[1]), int(re.search(r"No. Points: *(\d+)", head)[1])
        parts = 2 if re.search(r"Flags:.*complex", head) else 1
        order = [line.split()[1].lower() for line in head.split("\nVariables:", 1)[1].strip().splitlines()[:columns]]
        body, width = cut + len(b"Binary:\n"), columns * parts
        at = body + 8 * width * points
        wanted = ["onoise_spectrum"] if d.analysis[0] == "noise" else [f"v({n.lower()})" for n in d.watch]
        if not set(wanted) <= set(order):
            continue
        table = array.array("d", data[body:at])
        places = [parts * order.index(name) + p for name in wanted for p in range(parts if d.analysis[0] == "ac" else 1)]
        return [[0.0 if d.analysis[0] == "op" else table[width * k]] + [table[width * k + p] for p in places] for k in range(points)]
    return []


def espice(program, d, folder, workers, backend):
    deck, out = os.path.join(folder, "deck.sp"), os.path.join(folder, "out.raw")
    open(deck, "w").write(deck_text(d))
    began = time.perf_counter()
    try:
        done = subprocess.run(["taskset", "-c", ",".join(map(str, sorted(run.cores(workers)))), program, "--backend", backend, "--timing-in-depth", "--format=binary", "--tokenizer", "ngspice", "-b", "-r", out, deck], capture_output=True, text=True, timeout=LIMIT, cwd=folder,
                              env=os.environ | {"ESPICE_THREADS": str(workers), "ESPICE_SOLVER_THREADS": str(workers)})
    except subprocess.TimeoutExpired:
        return {"status": f"over {LIMIT} s"}
    whole, log = time.perf_counter() - began, done.stdout + done.stderr
    if done.returncode or not os.path.exists(out):
        said = [line.strip() for line in log.splitlines() if re.search(r"error|fail|refus|unsupp|not conv", line, re.I) and not line.startswith("timing")]
        return {"status": f"stopped ({done.returncode}): " + "; ".join(dict.fromkeys(said))[:300]}
    spent = [float(v) / 1e3 for v in re.findall(r"(?:active_total=|Problem creation[^:]*: )([\d.]+)ms", log)]
    newton = re.findall(r"timing: (\w+) newton: (.*)", log)
    steps = re.findall(r"attempt=(\d+) accepted=(\d+)", log)
    return {"status": "ok", "whole": whole, "run": sum(spent), "newton": newton, "attempts": steps[-1] if steps else None, "said": [line for line in log.splitlines() if re.search(r"warn|gpu|cuda", line, re.I)][:5], "rows": raw(out, d)}


def core(d, folder, workers):
    d.watch = d.watch[:64]
    began = time.perf_counter()
    out = run.core(d.core_text(), os.path.join(folder, "core"), workers, 1, [f"noise={d.watch[0]}"] if d.analysis[0] == "noise" else [])
    whole = time.perf_counter() - began
    if "run_ns" not in out:
        return {"status": out["status"]}
    return {"status": out["status"], "whole": whole, "run": (out["build_ns"] + out["run_ns"][0]) * 1e-9, "rows": run.rows_of_core(d, out), **{k: out.get(k) for k in ("steps", "plan", "continuation")}}


def main():
    program, label, *rest = WORDS
    options, names = {"workers": "1", "backend": "cpu", "seconds": "280"}, []
    for word in rest:
        key, equals, value = word.partition("=")
        if equals:
            options[key] = value
        else:
            names.append(word)
    workers, began = int(options["workers"]), time.time()
    place = os.path.join(OUT, f"{label}.{workers}")
    os.makedirs(place, exist_ok=True)
    folder = f"/dev/shm/espice-cover.{os.getpid()}"
    os.makedirs(folder)
    try:
        copy = shutil.copy(program, os.path.join(folder, "program")) if not label.startswith("core") else None
        for name in names or [c["name"] for c in run.CIRCUITS if c["set"] != "have"]:
            if name in HELD:
                continue
            words = [w[:-5].split(".", 1)[1] for w in os.listdir(os.path.join(run.ROOT, "fine")) if w.startswith(name + ".")]
            if all(os.path.exists(os.path.join(place, f"{name}.{w}.json")) for w in words) and words:
                continue
            for word, d in run.decks(name) or ():
                path = os.path.join(place, f"{name}.{word}.json")
                if os.path.exists(path):
                    continue
                if time.time() - began > float(options["seconds"]):
                    return print("more to do", flush=True)
                best = None
                try:
                    for _ in range(3):
                        got = core(d, folder, workers) if copy is None else espice(copy, d, folder, workers, options["backend"])
                        if "run" not in got:
                            best = best or got
                            break
                        if best:
                            got["whole"], got["run"] = min(got["whole"], best["whole"]), min(got["run"], best["run"])
                        best = got
                        if got["whole"] > 3:
                            break
                except run.deck.Unsupported as error:
                    best = {"status": f"no way in: {error}"}
                rows = best.pop("rows", [])
                truth = [row[:len(d.watch) * (2 if d.analysis[0] == "ac" else 1) + 1] for row in run.truth_of(name, word)]
                best |= {"points": len(rows), "reaches the end": reaches_end(d, rows), "error": run.apart(d.analysis[0], rows, truth), "transistors": d.transistors(), "nodes": len(d.nodes)}
                json.dump(best, open(path, "w"), indent=1)
                print(f"{name}.{word}: {best['status'][:150]}, run {best.get('run')}, whole {best.get('whole')}, error {best['error']}, {len(rows)} points", flush=True)
        print("all done", flush=True)
    finally:
        shutil.rmtree(folder)


def table():
    labels = WORDS[1:]
    records = {label: {f[:-5]: json.load(open(os.path.join(OUT, label, f))) for f in sorted(os.listdir(os.path.join(OUT, label))) if f.endswith(".json")} for label in labels}
    print("\t".join(["deck", "nodes"] + [f"{label} {what}" for label in labels for what in ("run ms", "whole ms", "worst", "rms", "points")]))
    for name in sorted(set().union(*records.values())):
        cells = [name, str(next(r[name]["nodes"] for r in records.values() if name in r))]
        for label in labels:
            r = records[label].get(name, {"status": "not run"})
            cells += [f"{1e3 * r['run']:.2f}", f"{1e3 * r['whole']:.1f}", *([f"{e:.2g}" for e in r["error"]] if r["error"] else ["-", "-"]), str(r["points"]) + ("" if r["reaches the end"] else " SHORT")] if "run" in r else [re.sub(r"/dev/shm/\S+: ", "", r["status"])[:60], "", "", "", ""]
        print("\t".join(cells))


if __name__ == "__main__":
    table() if WORDS[0] == "table" else main()
