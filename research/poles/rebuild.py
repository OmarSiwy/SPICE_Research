"""Poles and zeros against the circuit's own .ac: H(jw) = K prod(jw - z) / prod(jw - p) with one K, for outputs drawn from the deck's nodes.
Use: rebuild.py <circuit-spice> <deck that ends in a .pz card> <seed> [folder to run in]   prints the spread of log K over the band. Needs numpy."""
import csv, os, random, re, subprocess, sys, tempfile
import numpy as np

exe, deck, seed = sys.argv[1], sys.argv[2], int(sys.argv[3]); where = sys.argv[4] if len(sys.argv) > 4 else "."
rng = random.Random(seed); body = open(deck).read(); body = body[:body.lower().rindex(".pz")]
sources = re.findall(r"^\s*(v\w+)\s", body, re.I | re.M); src = rng.choice(sources)
nodes = sorted({w for l in body.split("\n") if re.match(r"\s*[rcm]\w*\s", l, re.I) for w in l.split()[1:3]} - {"0", "gnd"})

def run(card, driven, folder):
    text = re.sub(rf"^(\s*{src}\s+\S+\s+\S+)(.*)$", r"\1\2 ac 1", body, count=1, flags=re.I | re.M) if driven else body
    path = os.path.join(folder, "deck.cir"); open(path, "w").write(text + card + "\n.end\n")
    said = subprocess.run([exe, path, "out=" + path + ".csv"], capture_output=True, text=True, cwd=where, timeout=300).stdout
    return said, list(csv.reader(open(path + ".csv")))

for node in rng.sample(nodes, min(3, len(nodes))):
    with tempfile.TemporaryDirectory() as folder:
        said, rows = run(f".pz v({node}) {src}", False, folder); value = [float(x) for x in rows[1]]; roots = {"pole": [], "zero": []}
        for k in range(0, len(value), 2): roots["pole" if "pole" in rows[0][k] else "zero"].append(complex(value[k], value[k + 1]))
        told = re.findall(r"\([^()]*(?:not found|counted|not be all)[^()]*\)", said)
        _, rows = run(".ac dec 2 1 1e12", True, folder); at = next(i for i, h in enumerate(rows[0]) if f"v({node})".lower() in h.lower())
        data = np.array([[float(x) for x in r] for r in rows[1:]]); s = 2j * np.pi * data[:, 0]; H = abs(data[:, at] + 1j * data[:, at + 1])
        built = np.array([np.log(abs(x - np.array(roots["zero"]))).sum() - np.log(abs(x - np.array(roots["pole"]))).sum() for x in s])
        heard = H > 1e-9 * H.max(); spread = np.ptp(np.log(H[heard]) - built[heard])
        print(f"{src} to {node}: {len(roots['pole'])} poles, {len(roots['zero'])} zeros, log K within {spread:.1e} at {heard.sum()} points, |H| {H.max():.1e}; {' '.join(told) or 'whole'}")
