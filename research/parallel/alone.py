"""What a run does on one thread though it was given many: the rule "what is independent runs in parallel", asked of the clock.

    python3 alone.py decks FOLDER             the decks of README.md's section 6
    python3 alone.py show PROGRAM DECK..      the first thread's time in every function, less the helpers' mean in the same one, on 8 threads
    python3 alone.py wall PROGRAM DECK..      wall, user and system time on 1 and on 8 threads, the better of two runs

What the first thread alone spends is a loop that nobody else shares, or its larger part of one that is cut unevenly. PERF names the tool.
"""
import collections, os, pathlib, re, resource, subprocess, sys, time

SIZED = pathlib.Path("/home/omare/Documents/Projects/Ongoing/spice-work/conformance-bench/tests/netlist/sized")
TREE = pathlib.Path("/home/omare/Documents/Projects/Ongoing/spice-work/unlike/gen.py")
PERF = os.environ.get("PERF", "perf")
THREADS = 8


def decks(folder):
    folder = pathlib.Path(folder)

    def body(name):
        return [l for l in (SIZED / f"{name}.sp").read_text().splitlines() if not re.match(r"\.(end$|hb|noise|ac|sp|tf|tran|four|save|dc|sens|op)\b", l, re.I)]

    def write(name, lines, cards):
        (folder / f"{name}.cir").write_text("\n".join(lines + cards + [".end"]) + "\n")
    for size in (100, 1000):
        amplifier = body(f"hb_amplifier_{size}")
        write(f"pss_{size}", amplifier, [".pss 100meg 256", ".save v(out)"])
        write(f"pac_{size}", amplifier, [".pac 100meg dec 10 1k 10meg 3", ".save v(out)"])
        write(f"pnoise_{size}", amplifier, [".pnoise v(out) vin dec 10 1k 10meg 100meg"])
        write(f"hb_{size}", amplifier, [".hb 100meg 32", ".save v(out)"])
    for size in (10000, 100000):
        for kind in ("noise", "sp"):
            (folder / f"{kind}_{size}.cir").write_text((SIZED / f"{kind}_amplifier_{size}.sp").read_text())
    text = subprocess.run([sys.executable, TREE, "same", "1"], capture_output=True, text=True, check=True).stdout.splitlines()
    tree = [l for l in text if not l.startswith((".save", ".tran", ".end"))]
    write("dc_temp", tree, [".dc temp -40 125 1", ".save v(out1)"])
    write("noise_in_time", tree, [".tran 10p 2n", ".trannoise v(out1) points=20", ".save v(out1)"])
    small = [l.replace("vin in 0 0 pulse", "vin in 0 dc 0 ac 1 pulse") for l in tree]
    write("several", small, [".tran 10p 2.4n", ".ac dec 20 1meg 100g", ".noise v(out1) vin dec 20 1meg 100g", ".dc vin 0 1.1 0.01", ".op", ".save v(out1)"])
    write("step_8", tree, [".tran 10p 2.4n", ".save v(out1)", ".meas tran d when v(out1)=0.55 fall=1", ".step temp list -40 -10 20 50 70 85 100 125"])
    side = 300
    with open(folder / "mesh.cir", "w") as out:
        out.write("mesh\nv1 n0_0 0 pulse(0 1 0 10p 10p 1n 2n)\n")
        for i in range(side):
            for j in range(side):
                if i + 1 < side:
                    out.write(f"rh{i}_{j} n{i}_{j} n{i+1}_{j} 1.{(i*7+j)%10}\n")
                if j + 1 < side:
                    out.write(f"rv{i}_{j} n{i}_{j} n{i}_{j+1} 1.{(i+j*3)%10}\n")
                out.write(f"c{i}_{j} n{i}_{j} 0 1.{(i*3+j)%10}f\n")
        out.write(f".op\n.save v(n{side-1}_{side-1})\n.end\n")


def run(program, deck, threads):
    before, began = resource.getrusage(resource.RUSAGE_CHILDREN), time.perf_counter()
    subprocess.run([program, deck, f"threads={threads}", "out=alone.out"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    after = resource.getrusage(resource.RUSAGE_CHILDREN)
    return time.perf_counter() - began, after.ru_utime - before.ru_utime, after.ru_stime - before.ru_stime


def show(program, names, most=12):
    for deck in names:
        _, user, _ = run(program, deck, THREADS)
        period = max(100_003, int(3.9e9 * user / 20_000) | 1)
        subprocess.run([PERF, "record", "-q", "-e", "cycles:u", "-c", str(period), "-o", "alone.perf", "--", program, deck, f"threads={THREADS}", "out=alone.out"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        told = subprocess.run([PERF, "script", "-i", "alone.perf", "-F", "tid,ip,sym"], capture_output=True, text=True).stdout
        by = collections.defaultdict(collections.Counter)
        for line in told.splitlines():
            found = re.match(r"\s*(\d+)\s+[0-9a-f]+\s+(.*)", line)
            if found:
                by[int(found[1])][found[2][:64]] += 1
        first, unit = by[min(by)], period / 3.9e6
        alone = {f: count - sum(by[t][f] for t in by if t != min(by)) / (THREADS - 1) for f, count in first.items()}
        print(f"{os.path.basename(deck)}: first thread {sum(first.values()) * unit:.0f} ms, of it alone {sum(max(a, 0) for a in alone.values()) * unit:.0f}")
        for name, count in sorted(alone.items(), key=lambda x: -x[1])[:most]:
            if count > 0.01 * sum(first.values()):
                print(f"  {count * unit:9.1f} ms  {name}")


def wall(program, names):
    for deck in names:
        for threads in (1, THREADS):
            took = min(run(program, deck, threads) for _ in range(2))
            print(f"{os.path.basename(deck):20s} threads {threads}: wall {took[0] * 1e3:7.0f} ms, user {took[1] * 1e3:7.0f}, system {took[2] * 1e3:6.0f}", flush=True)


if __name__ == "__main__":
    what, *rest = sys.argv[1:]
    decks(*rest) if what == "decks" else {"show": show, "wall": wall}[what](rest[0], rest[1:])
