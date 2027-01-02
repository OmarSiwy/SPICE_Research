"""Circuits whose period a user asks for, each against its own settled, careful transient (kept in truth/).
Imported by the others: truth(name), run(program, text, tag), off(got, want)."""
import concurrent.futures, os, pickle, re, subprocess, sys
import numpy as np
sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
M = os.environ["MINE"]  # where runs and truths are kept
sys.path[:0] = [HERE + "/../frontend", HERE]
from corpus import plots_of
import battery
C = dict(battery.C)
def num(s): return float(s.replace("meg", "e6").replace("g", "e9").replace("k", "e3"))
def run(program, text, tag, limit=300, mem="4G"):
    "The plots of a deck, as (name, columns, array), what was said, and the exit code."
    path = f"{M}/runs/{tag}"; os.makedirs(os.path.dirname(path), exist_ok=True)
    if os.environ.get("REUSE") and os.path.exists(path + ".raw"):
        said = open(path + ".txt").read(); return tables(path + ".raw"), said, int(said.rsplit("exit ", 1)[1])
    open(path + ".cir", "w").write("trial\n" + text + "\n.end\n")
    if os.path.exists(path + ".raw"): os.unlink(path + ".raw")
    r = subprocess.run([os.environ["R"], "timeout", str(limit), program, path + ".cir", "out=" + path + ".raw", "format=raw", "threads=1"], stdin=subprocess.DEVNULL, capture_output=True, text=True, env={**os.environ, "MEM": mem})
    said = r.stdout + r.stderr; open(path + ".txt", "w").write(said + f"\nexit {r.returncode}\n")
    return tables(path + ".raw") if os.path.exists(path + ".raw") else [], said, r.returncode
def tables(path):
    out = []
    for name, cols, table in plots_of(open(path, "rb").read()):
        v = np.frombuffer(table.values, dtype=float); v = v.reshape(-1, 2) @ np.array([1, 1j]) if table.both else v
        out.append((name, cols, v.reshape(-1, len(cols))))
    return out
def wave(plot, free=False):
    _, cols, rows = plot; t = rows[:, 0].real; T = t[-1] - t[0]; out = {}
    for j, c in enumerate(cols[1:], 1):
        # Less its mean, whose own sum with the harmonic is zero on equal points alone.
        w = rows[:, j].real; mean = np.trapezoid(w, t) / T; first = 2 * np.trapezoid((w - mean) * np.exp(-2j * np.pi * (t - t[0]) / T), t) / T
        out[c] = (mean, abs(first) if free else first, w.max() - w.min())
    return out
def off(got, want):
    "The worst column by its mean or first harmonic, over the true swing."
    return max(((max(abs(got[c][0] - v[0]), abs(got[c][1] - v[1])) / v[2], c) for c, v in want.items() if v[2] > (1e-5 if c.startswith("v(") else 1e-9) and c in got), default=(0, ""))
def truth(name, deck=None):
    "By two careful runs of the base program, the second twice as long; (wave, how far the two are apart)."
    tag = re.sub(r"\W+", "_", name); path = f"{M}/truth/{tag}.pickle"
    careful = path.replace(".pickle", ".careful")
    if os.path.exists(careful): return pickle.load(open(careful, "rb"))
    if os.path.exists(path): return pickle.load(open(path, "rb"))
    text, tone, settle = deck or C[name]; T = 1 / num(tone.split()[-1]); found = []
    for many in (settle, 2 * settle):
        plots, said, code = run(os.environ["BASE"], text + f".option reltol=1e-4\n.tran {T/2000:g} {many*T:.9g} {(many-1)*T:.9g} {T/2000:g}", f"truth/{tag}_{many}", 1500)
        if not plots or "NOT COMPLETE" in said: return None
        found.append(wave(plots[0]))
    got = (found[1], off(found[0], found[1])[0]); os.makedirs(os.path.dirname(path), exist_ok=True); pickle.dump(got, open(path, "wb")); return got
def many(jobs, of):
    with concurrent.futures.ThreadPoolExecutor(4) as pool: return list(pool.map(of, jobs))
