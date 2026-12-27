"""stays.py <circuit of the coverage table>...: of two points that lie apart, which is at rest? The lead's test, 27 December 2026, with `solver`'s objection built in.

    FINAL=<folder with bin/circuit-spice> python3 stays.py digital_pll.tran caravel_clocking.tran

Every source is held at its value of time 0, and each program is started in time (`uic`) from every node volt of a point and runs for 3 ns and for 10 ms. One that leaves in the short run is no solution. One that stays there may still be slow and not at rest: a net between shut
transistors, with fractions of a femtofarad, takes milliseconds, and `digital_pll` stands so where ngspice ends its transient operating point after 10 us; the long run tells. Neither sees a wire that nothing holds, for that stays wherever it is put."""
import os
import re
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
import before
import final


def held(text):
    """Sources of time stand at their first value."""
    def still(m):
        words = re.split(r"[\s,]+", m[3].strip("( "))
        return f"{m[1]} dc {words[1] if m[2].lower() == 'pwl' else words[0]}"
    return re.sub(r"(?mi)^(v\S+ \S+ \S+)(?: dc \S+)? (pulse|pwl|sin)\s*\(([^)]*)\)", still, text)


def points(program, text, folder):
    """The first and the last point of a run, node by node; its words where it has none."""
    out = folder + "/o.raw"
    open(folder + "/deck.cir", "w").write(text)
    done = subprocess.run([program, "-b", "-r", out, "deck.cir"] if program == final.NG else [program, "deck.cir", "out=" + out, "format=raw", "threads=4"], cwd=folder, capture_output=True, text=True, errors="replace",
                          env={"HOME": folder, "XDG_DATA_HOME": folder, "PATH": "/usr/bin"})
    if done.returncode or not os.path.exists(out):
        return " ".join((done.stdout + done.stderr).split())[-300:]
    found = [{n: v for n, v in point.items() if n.startswith("v(")} for point in before.ends(out)]
    os.remove(out)
    return found


def far(a, b):
    apart = sorted(((abs(a[n] - b[n]), n) for n in a.keys() & b.keys()), reverse=True)
    return f"{sum(d > before.FAULT for d, _ in apart)} of {len(apart)} nodes over {before.FAULT} V apart, the most {apart[0][0]:.3g} V at {apart[0][1]}"


programs = {"ours": final.FINAL + "/bin/circuit-spice", "ngspice": final.NG}
for name in sys.argv[1:]:
    body = held(re.sub(r"(?mi)^\.(?:save|tran|op|ic|nodeset|end)\b.*\n?", "", final.deck_of(final.deck_path(name))))
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        rest = {who: points(program, body + "\n.save all\n.op\n.end\n", folder) for who, program in programs.items()}
        if any(isinstance(p, str) for p in rest.values()):
            print(name, rest if name.split(".")[0] not in before.HELD else "held out: one of them has no point")
            continue
        print(f"{name}: the two points: {far(rest['ours'][0], rest['ngspice'][0])}", flush=True)
        for start, (point, _) in rest.items():
            for who, program in programs.items():
                for card, length in ((".tran 20p 3n uic", "3 ns"), (".tran 100u 10m uic", "10 ms")):
                    ran = points(program, body + "\n" + "\n".join(f".ic {n}={v!r}" for n, v in point.items()) + f"\n.save all\n{card}\n.end\n", folder)
                    print(f"    from the point of {start}, {who}: {ran if isinstance(ran, str) else f'after {length} {far(ran[1], point)}; from the other point {far(ran[1], rest[next(w for w in rest if w != start)][0])}'}", flush=True)
