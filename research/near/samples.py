"""samples.py <folder> <count> <deck>...   a Monte Carlo's samples as first-order deviations from the nominal run.

Widths off by 2% and thresholds by 5 mV (one sigma, `vary.py`), `count` samples. Each is run whole and at a hundredth of its own mismatch, both at tolerances a
thousandth and steps of at most a twentieth of the print step (`order.py`: on a grid of its own each run brings noise that a factor of 100 magnifies); the nominal run plus a hundred times the small one's difference is what sensitivities would give, exact to first order, on real BSIM4. Told, over all nodes:
  wave     root mean square of what the first order misses, over that of the samples' own distance from the nominal run
  measure  for up to 60 nodes no source holds, evenly taken, and the saved ones: its first crossing of half its swing (its last value where it swings by under 0.2 V); the
           root mean square of the first order's miss over the samples' sigma, at the median node, the ninth of ten and the worst; and the first order's sigma over the true one,
           at the median node and the furthest from 1. Nodes whose sigma is under 1 fs or 10 uV are left out
  start    share of the points of an ordinary run's grid at which the first order lies nearer to the sample (the furthest node counts) than the straight line
           through the sample's own last two points does
  edge     how far the first order misses at most, in mV"""
import os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
import numpy as np
from contract import number
from vary import vary
ENGINE = os.environ.get("ENGINE", "/home/omare/Documents/Projects/Ongoing/spice-work/claude/work/bin/main-230f9ee8/circuit-spice")
TIGHT = ".options reltol=1e-6 vntol=1e-9 abstol=1e-15"

def run(folder, name, text, tight):
    path = os.path.join(folder, name + ".cir")
    text = re.sub(r"(?m)^\.save.*\n", "", text); text = text.replace("\n.end\n", "\n.save all\n" + (TIGHT + "\n" if tight else "") + ".end\n")
    if tight: text = re.sub(r"(?m)^\.tran (\S+) (\S+).*$", lambda m: f".tran {m[1]} {m[2]} 0 {number(m[1]) / 20:g}", text)
    open(path, "w").write(text)
    done = subprocess.run([ENGINE, path, "threads=1", "format=raw", "out=" + path + ".raw"], capture_output=True, text=True)
    if done.returncode: raise SystemExit(name + ": " + done.stderr[-300:])
    with open(path + ".raw", "rb") as f:
        names, points = [], 0
        while (line := f.readline().decode().rstrip("\n")) != "Binary:":
            if line.startswith("No. Points:"): points = int(line.split(":")[1])
            elif line[:1] == "\t": names.append(line.split("\t")[2].lower())
        table = np.frombuffer(f.read(), np.float64)[: points * len(names)].reshape(points, len(names)).copy()
    os.remove(path + ".raw"); os.remove(path)
    at = [i for i, n in enumerate(names) if n.startswith("v(")]
    return [names[i][2:-1] for i in at], table[:, 0], table[:, at]

def onto(grid, answer):
    _, t, v = answer; k = np.clip(np.searchsorted(t, grid, "right") - 1, 0, len(t) - 2); share = ((grid - t[k]) / (t[k + 1] - t[k]))[:, None]
    return v[k] * (1 - share) + v[k + 1] * share

def measure(grid, wave, level, swings):
    if not swings: return wave[-1]
    side = wave > level; turn = np.flatnonzero(side[1:] != side[:-1])
    if not len(turn): return np.nan
    k = turn[0]; return grid[k] + (level - wave[k]) / (wave[k + 1] - wave[k]) * (grid[k + 1] - grid[k])

def main():
    folder, count = sys.argv[1], int(sys.argv[2]); os.makedirs(folder, exist_ok=True)
    print(f"{'deck':20} {'mos':>5} {'samples':>7} {'wave':>6}   {'nodes':>5} {'miss':>7} {'9 of 10':>7} {'worst':>7}   {'sigma':>6} {'worst':>7}   {'start':>6} {'edge, mV':>9}")
    for deck in sys.argv[3:]:
        text = open(deck).read(); name = os.path.basename(deck)[:-4]; saved = [n.lower() for n in re.findall(r"v\((\S+?)\)", (re.search(r"(?m)^\.save.*$", text) or [""])[0])]
        held = {n.lower() for l in text.split("\n") if l[:1].lower() == "v" for n in l.split()[1:3]}
        nominal = run(folder, name, text, True); coarse = run(folder, name, text, False)[1]
        free = [n for n in nominal[0] if n not in held]; saved = sorted({n for n in saved if n not in held} | set(free[:: max(1, len(free) // 60)]))
        # The careful run's own points: no interpolation in the nominal one.
        grid = nominal[1]; base = nominal[2]; on_coarse = np.clip(np.searchsorted(grid, coarse), 0, len(grid) - 1)
        def sample(k):
            draw = dict(w=0.02, vth=0.005, seed=100 + k)
            whole, small = (onto(grid, run(folder, f"{name}.{k}.{s}", vary(text, scale=s, **draw), True)) for s in (1.0, 0.01))
            first = base + 100 * (small - base); off = whole - first
            own = whole[on_coarse]; h = np.diff(coarse); line = own[1:-1] + (own[1:-1] - own[:-2]) * (h[1:] / h[:-1])[:, None]
            nearer = np.abs(off[on_coarse][2:]).max(1) < np.abs(own[2:] - line).max(1)
            at = [nominal[0].index(n) for n in saved]
            return (off ** 2).mean(), ((whole - base) ** 2).mean(), whole[:, at], first[:, at], nearer.mean(), np.abs(off).max()
        with ThreadPoolExecutor(4) as pool: got = list(pool.map(sample, range(count)))
        misses, sigmas = [], []
        for i, n in enumerate(saved):
            wave = base[:, nominal[0].index(n)]; low, high = wave.min(), wave.max(); swings = high - low > 0.2; level = (low + high) / 2
            true, guess = (np.array([measure(grid, g[which][:, i], level, swings) for g in got]) for which in (2, 3)); good = np.isfinite(true) & np.isfinite(guess)
            sigma = true[good].std() if good.sum() > 2 else 0
            if sigma < (1e-15 if swings else 1e-5): continue
            misses.append(np.sqrt(((true - guess)[good] ** 2).mean()) / sigma); sigmas.append(guess[good].std() / sigma)
        misses, sigmas = np.array(misses or [np.nan]), np.array(sigmas or [np.nan])
        print(f"{name:20} {len(re.findall('(?m)^m', text)):5} {count:7} {np.sqrt(sum(g[0] for g in got) / sum(g[1] for g in got)):6.1%}   {len(misses):5} {np.median(misses):7.1%} {np.quantile(misses, .9):7.1%} {misses.max():7.1%}   {np.median(sigmas):6.3f} {sigmas[np.argmax(np.abs(sigmas - 1))]:7.3f}   {np.mean([g[4] for g in got]):6.1%} {max(g[5] for g in got) * 1e3:9.3g}", flush=True)

if __name__ == "__main__": main()
