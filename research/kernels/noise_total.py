#!/usr/bin/env python3
"""The integrated noise of the corpus' BSIM4 decks: the core and ngspice at the deck's own points a decade and at a thousand, where both rules
of integration have nothing left to guess.

    python3 -I noise_total.py <circuit-spice> <ngspice> <corpus/tests/netlist/noise> <deck>...

ngspice (`ninteg.c`) lays one power law through the whole density of a source between two points and takes the last point's value where the
slope is small; the core integrates each flicker source by its own law and the rest by trapezoids. The truth of a deck is the mean of the two
programs at a thousand points; the column `apart` says how far they are from each other there. Then each one's error at the deck's own points."""
import concurrent.futures, os, re, subprocess, sys, tempfile

CORE, NGSPICE, FOLDER, *DECKS = sys.argv[1:]
FINE = 1000


def totals(deck, points):
    """Output and input total of the core and of ngspice, `points` a decade (0: the deck's own)."""
    text = open(os.path.join(FOLDER, deck + ".sp")).read()
    line = re.search(r"(?im)^\.noise\s+(.*?)\s+dec\s+(\d+)\s+(.*)$", text)
    sweep = f"{line[1]} dec {points or line[2]} {line[3]}"
    bare = re.sub(r"(?im)^\.(noise|end)\b.*$", "", text)
    out = {}
    with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
        path = os.path.join(work, "a.sp")
        open(path, "w").write(f"{bare}\n.noise {sweep}\n.end\n")
        said = subprocess.run([CORE, path], capture_output=True, text=True).stdout
        out["core"] = [float(re.search(rf"(?m)^\s+{name}\s+(\S+)", said)[1]) for name in ("onoise_total", "inoise_total")]
        # The first line is a title whatever it says.
        open(path, "w").write(f"* a deck\n{bare}\n.control\nnoise {sweep}\nsetplot noise2\nprint onoise_total inoise_total\n.endc\n.end\n")
        said = subprocess.run([NGSPICE, "-b", path], cwd=work, capture_output=True, text=True).stdout
        out["ngspice"] = [float(re.search(rf"{name} = (\S+)", said)[1]) for name in ("onoise_total", "inoise_total")]
    return int(line[2]), out


with concurrent.futures.ThreadPoolExecutor(8) as pool:
    rows = list(zip(DECKS, pool.map(lambda deck: (totals(deck, 0), totals(deck, FINE)), DECKS)))
print(f"{'deck':44} {'a decade':>8} {'total':6} {'truth':>11} {'apart':>8} {'core':>8} {'ngspice':>8}")
worse = 0
for deck, ((points, own), (_, fine)) in rows:
    for k, which in enumerate(("output", "input")):
        truth = (fine["core"][k] + fine["ngspice"][k]) / 2
        off = [abs(own[who][k] / truth - 1) for who in ("core", "ngspice")]
        worse += off[0] > off[1]
        print(f"{deck if k == 0 else '':44} {points if k == 0 else '':>8} {which:6} {truth:11.5e} {abs(fine['core'][k] - fine['ngspice'][k]) / truth:8.1e} {off[0]:8.2%} {off[1]:8.2%}{'  ngspice nearer' if off[0] > off[1] else ''}")
print(f"{worse} of {2 * len(rows)} totals where ngspice is nearer")
