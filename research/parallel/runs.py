"""What a run of a `.mc` costs beside others: decks, counts and time grids.

    python3 runs.py decks FOLDER          the op-amp and a clock tree of 666 transistors with mismatch, at rest, in `.ac`, in time; copies of the op-amp
    python3 runs.py count PROGRAM DECK..  user instructions of each deck on one thread (PERF names the tool)
    python3 runs.py scale PROGRAM DECK..  the least wall of three and the processor's time at 1 to 16 threads: only as good as the machine is quiet
    python3 runs.py grid RAW              do the runs of a deck without `.meas`, written with format=raw, take the same time points?
"""
import os, pathlib, re, struct, subprocess, sys, time

HERE = pathlib.Path(__file__).resolve().parent
TREE = pathlib.Path("/home/omare/Documents/Projects/Ongoing/spice-work/unlike/gen.py")
SPREAD = " delvto={agauss(0,3m,1)}"


def decks(folder):
    folder = pathlib.Path(folder)
    lines = (HERE.parent / "sizing/opamp.cir").read_text().splitlines()
    amp = "\n".join(l + SPREAD if re.match(r"m\d", l) else l for l in lines) + "\n"
    still = amp.replace("vin inp 0 dc 0.7 ac 1 180", "vin inp 0 pwl(0 0.7 10n 0.7 11n 0.8)").replace("lfb out inn 1g", "rfb out inn 1").replace("cfb inn 0 1\n", "")
    text = subprocess.run([sys.executable, TREE, "same", "1"], capture_output=True, text=True, check=True).stdout.splitlines()
    tree = "\n".join(l + SPREAD if re.match(r"m[pn]\d", l) else l for l in text if not l.startswith((".save", ".tran", ".end"))) + "\n"
    ac = ".ac dec 20 10 1g\n.save v(out)\n.meas ac gain find vdb(out) at=10\n.meas ac fu when vdb(out)=0 fall=1\n"
    delay = ".tran 10p 2.4n\n.save v(out1)\n.meas tran d when v(out1)=0.55 fall=1\n"
    for name, body in {"op": amp + ".op\n.save i(vdd)\n", "ac": amp + ".op\n" + ac, "tran": still + ".tran 1n 1u\n.save v(out)\n.meas tran hi max v(out)\n",
                       "tree_op": tree + ".op\n.save v(out1)\n", "tree_tran": tree + delay}.items():
        for runs in (1, 33, 257, 1001):
            (folder / f"{name}_{runs}.cir").write_text(f"{body}.mc {runs}\n.end\n")
    # The circuit kept and one source moved: what a run costs that builds nothing.
    (folder / "kept_op.cir").write_text(amp + ".dc vin 0.699 0.701 2u\n.save v(out)\n.end\n")
    (folder / "kept_tree.cir").write_text(tree + ".dc vdd 1.099 1.101 20u\n.save v(out1)\n.end\n")
    # Alike copies side by side: what lanes over runs could make of the transient.
    head = [l for l in still.splitlines()[1:] if re.match(r"[.+*]", l)]
    body = [l for l in still.splitlines()[1:] if not re.match(r"[.+*]", l)]
    for copies in (1, 4, 8, 16, 64):
        out = ["copies", *head, "vdd vdd 0 1.8"]
        for k in range(copies):
            for l in body:
                w = l.replace(SPREAD, "").split()
                if w[0] != "vdd":
                    n = 5 if w[0][0] == "m" else 3
                    out.append(" ".join([f"{w[0]}_{k}"] + [x if x in ("vdd", "0") else f"{x}_{k}" for x in w[1:n]] + w[n:]))
        (folder / f"copies_{copies}.cir").write_text("\n".join(out + [".tran 1n 1u", ".save v(out_0)", ".end"]) + "\n")


def count(program, names):
    for name in names:
        done = subprocess.run([os.environ.get("PERF", "perf"), "stat", "-x,", "-e", "instructions:u", program, name, "threads=1", "out=/dev/null"], capture_output=True, text=True)
        print(name, next(l for l in done.stderr.splitlines() if "instructions" in l).split(",")[0], "" if done.returncode == 0 else f"exit {done.returncode}")


def scale(program, names):
    for name in names:
        for threads in (1, 2, 4, 8, 12, 16):
            least = None
            for _ in range(3):
                began = time.perf_counter()
                child = subprocess.Popen([program, name, f"threads={threads}", "out=/dev/null"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                used = os.wait4(child.pid, 0)[2]
                took = (time.perf_counter() - began, used.ru_utime + used.ru_stime, used.ru_maxrss // 1024)
                least = min(least or took, took)
            print(f"{name} threads {threads:2d}: wall {least[0]:.3f} s, processor {least[1]:.2f} s, most memory {least[2]} MB", flush=True)


def grid(path):
    data, at, runs = pathlib.Path(path).read_bytes(), 0, []
    while (at := data.find(b"No. Variables:", at)) >= 0:
        columns, points = (int(re.search(key + rb":\s*(\d+)", data[at:at + 400]).group(1)) for key in (rb"No. Variables", rb"No. Points"))
        start = data.find(b"Binary:\n", at) + 8
        runs.append(struct.unpack(f"<{columns * points}d", data[start:start + 8 * columns * points])[::columns])
        at = start + 8 * columns * points
    print(len(runs), "runs; points", min(map(len, runs)), "to", max(map(len, runs)), "; grids that differ from the first:", sum(r != runs[0] for r in runs))


if __name__ == "__main__":
    what, *rest = sys.argv[1:]
    {"decks": lambda: decks(*rest), "count": lambda: count(rest[0], rest[1:]), "scale": lambda: scale(rest[0], rest[1:]), "grid": lambda: grid(*rest)}[what]()
