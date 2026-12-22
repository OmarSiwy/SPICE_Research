#!/usr/bin/env python3
"""The forecast against the clock, on every case of research/vs-ngspice.

Usage (after `zig build command` and `circuit-core calibrate store=<folder>`):
    python3 -I accept.py run <circuit-core> <store>    # timed: hold the machine alone
    python3 -I accept.py table                         # from logs/runs.json alone

`run` tells and times every case three ways with an empty log (the pick, one
thread pinned, every core pinned), then asks again for each case with the
log of all the others. A case's own record would hand it its own counts, so
two logs are used: without the case (`others`), and without its whole family
(`strangers`: no other size or shuffle of the same circuit either). The
time taken is the same run's in all three, so only the telling differs.

The acceptance is plan item 5: the time inside the range in at least 9 of
10, the middle within 1.5 times in 7 of 10, the pick the faster in 9 of 10. The
width of the range is printed beside it: a range that is wide enough
always holds.
"""
import json
import os
import re
import statistics
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
VS = os.path.join(HERE, "..", "vs-ngspice")
sys.path.insert(0, VS)  # `-I` leaves it out
sys.dont_write_bytecode = True
import compare  # noqa: E402
RECORDS = os.path.join(HERE, "logs", "runs.json")
# Runs this close are a tie: neither choice is wrong.
TIE = 1.05


def family(name):
    """The circuit a case is a size, a shuffle or a multiple of."""
    return re.sub(r"_(\d+k?|shuffled|m4|stiff|cs|amp)", "", name)


def ask(binary, store, dump, pins=()):
    done = subprocess.run([binary, "estimate", dump, f"store={store}", "--json", *pins], capture_output=True, text=True)
    if done.returncode != 0:
        raise SystemExit(f"estimate failed on {dump}: {done.stderr[-2000:]}")
    return json.loads(done.stdout)


def simulate(binary, store, dump, pins=()):
    """One logged run: the record's own text, or why there is none."""
    log = os.path.join(store, "runs.log")
    if os.path.exists(log):
        os.remove(log)
    done = subprocess.run([binary, "run", dump, f"store={store}", *pins], capture_output=True, text=True)
    if done.returncode != 0 or not os.path.exists(log):
        return None, (done.stdout + done.stderr)[-1500:]
    return open(log).read().strip(), None


def field(record, name):
    found = re.search(rf"\.{name} ?= ?([-+0-9.eE]+)", record)
    if not found:
        raise SystemExit(f"a record without {name}: {record[:300]}")
    return float(found.group(1))


def run(binary, store):
    calibration = open(os.path.join(store, "calibration.zon")).read()
    cores = int(re.search(r"\.cores ?= ?(\d+)", calibration).group(1))
    out = {"machine": compare.machine(), "load": compare.load(), "cases": {}}
    with tempfile.TemporaryDirectory() as work:
        with open(os.path.join(work, "calibration.zon"), "w") as handle:
            handle.write(calibration)
        for name, make in compare.CASES.items():
            description = make()
            if description.watch is compare.SWINGING:
                description.watch = description.nodes[:1]
            dump = os.path.join(work, f"{name}.txt")
            with open(dump, "w") as handle:
                handle.write(description.core_text())
            case = {"family": family(name), "kind": description.analysis[0], "runs": {}}
            for way, pins in (("pick", ()), ("one", ("threads=1",)), ("all", (f"threads={cores}",))):
                record, failure = simulate(binary, work, dump, pins)
                case["runs"][way] = {"record": record, "failure": failure}
            out["cases"][name] = case
            print(name, "taken", [field(r["record"], "taken_seconds") if r["record"] else r["failure"] for r in case["runs"].values()], flush=True)
        for name, case in out["cases"].items():
            if not case["runs"]["pick"]["record"]:
                continue
            dump = os.path.join(work, f"{name}.txt")
            for log, keep in (("nothing", lambda n, c: False), ("others", lambda n, c: n != name), ("strangers", lambda n, c: c["family"] != case["family"])):
                with open(os.path.join(work, "runs.log"), "w") as handle:
                    for other, kept in out["cases"].items():
                        if keep(other, kept) and kept["runs"]["pick"]["record"]:
                            handle.write(kept["runs"]["pick"]["record"] + "\n")
                case[log] = ask(binary, work, dump)
    out["load_after"] = compare.load()
    os.makedirs(os.path.dirname(RECORDS), exist_ok=True)
    with open(RECORDS, "w") as handle:
        json.dump(out, handle, indent=1)


def told(case, log):
    """The range of the way that ran, as the answer under `log` gives it."""
    threads = int(field(case["runs"]["pick"]["record"], "threads"))
    for option in case[log]["options"]:
        if option["backend"] == "cpu" and option["threads"] == threads:
            return option
    raise SystemExit("the way that ran is no option")


def table():
    data = json.load(open(RECORDS))
    cases = data["cases"]
    print(f"{data['machine']['cpu']}, {data['machine']['vcpus']} threads, load {data['load']} to {data['load_after']}\n")
    failed = [n for n, c in cases.items() if not c["runs"]["pick"]["record"]]
    for log in ("nothing", "others", "strangers"):
        inside, near, widths, misses, rows = 0, 0, [], [], []
        for name, case in cases.items():
            if name in failed:
                continue
            taken = field(case["runs"]["pick"]["record"], "taken_seconds")
            option = told(case, log)
            low, middle, high = (option["seconds"][k] for k in ("low", "middle", "high"))
            ok = low <= taken <= high
            inside += ok
            near += 1 / 1.5 <= taken / middle <= 1.5
            widths.append(high / low)
            rows.append((name, low, middle, high, taken, ok))
            if not ok or not 1 / 1.5 <= taken / middle <= 1.5:
                misses.append(name)
        count = len(rows)
        print(f"log of {log}: inside {inside} of {count}, middle within 1.5x {near} of {count}, "
              f"width high/low median {statistics.median(widths):.1f}, {min(widths):.1f} to {max(widths):.1f}")
        for name, low, middle, high, taken, ok in rows:
            print(f"  {name:24s} {low * 1e3:10.2f} {middle * 1e3:10.2f} {high * 1e3:10.2f} ms   taken {taken * 1e3:10.2f}   {taken / middle:5.2f} {'' if ok else 'OUTSIDE'}")
        print()
    right, both = 0, 0
    print("the pick: threads picked, one thread's time, every core's")
    for name, case in cases.items():
        one, every = (case["runs"][w]["record"] for w in ("one", "all"))
        if not one or not every or not case["runs"]["pick"]["record"]:
            continue
        both += 1
        threads = int(field(case["runs"]["pick"]["record"], "threads"))
        a, b = field(one, "taken_seconds"), field(every, "taken_seconds")
        chosen, other = (a, b) if threads == 1 else (b, a)
        ok = chosen <= other * TIE
        right += ok
        print(f"  {name:24s} {threads}  {a * 1e3:10.2f} {b * 1e3:10.2f} {'' if ok else f'WRONG by {chosen / other:.2f}'}")
    print(f"the pick is the faster, or within {TIE}, in {right} of {both}")
    print(f"did not complete, so not counted: {', '.join(failed) or 'none'}")
    for name in failed:
        print(f"  {name}: {cases[name]['runs']['pick']['failure'][-300:]}")


if __name__ == "__main__":
    if sys.argv[1:2] == ["run"] and len(sys.argv) == 4:
        run(*sys.argv[2:])
    elif sys.argv[1:] == ["table"]:
        table()
    else:
        raise SystemExit(__doc__)
