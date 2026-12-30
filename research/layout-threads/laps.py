"""laps.py <clocked log> <raw log>: ms a direction of worker 0 by phase, the workers' mean beside it, and what the phase's bytes from memory make of it in GB/s; then the regions."""
import collections, subprocess, sys, re
TICK = 3.5e9
D = collections.defaultdict(dict); p = None
for l in subprocess.run([sys.executable, sys.argv[0].replace("laps", "bytes"), sys.argv[2]], capture_output=True, text=True).stdout.splitlines():
    if l.startswith("=="): p = l.split()[1]; continue
    m = re.match(r"\s+(\w+)\s+calls\s+(\d+)\s+from memory\s+([\d.]+) MB", l) or re.match(r"\s+([\w.]+)\s+calls\s+(\d+)\s+from memory\s+([\d.]+) MB", l)
    if m: D[p][m[1]] = float(m[3]); continue
    m = re.match(r"\s+((?:held|own) [\w ]+?)\s+([\d.]+) MB a direction", l)
    if m: D[p][m[1]] = float(m[2])
runs = []
for l in open(sys.argv[1]):
    if l.startswith("== "): runs.append((l.split()[2], {}, {})); 
    elif l.startswith("clock ") and " whole " not in l:
        w = l.split(); d = dict(zip(w[2::2], w[3::2])); runs[-1][1][w[1]] = int(d["wall"]) / TICK
    elif l.startswith("phase "):
        head, rest = l.split(": directions "); n = int(rest.split()[0]); t = list(map(int, rest.split(" ticks ")[1].split(" counts ")[0].split())); runs[-1][2][head[6:]] = (t[0] / n / TICK * 1e3, sum(t) / len(t) / n / TICK * 1e3)
for w in ("w1", "w4", "w8"):
    mine = [r for r in runs if r[0] == w]
    if not mine: continue
    print("==", w, len(mine), "runs; s of the runs:", " ".join(f"{sum(v for k, v in r[1].items() if '.' not in k):.1f}" for r in mine))
    for name in mine[0][2]:
        t = [r[2][name][0] for r in mine]; b = D.get(w, {}).get(name, 0)
        print(f"   {name:14s} worker 0 " + " ".join(f"{x:6.3f}" for x in t) + "  mean " + " ".join(f"{r[2][name][1]:6.3f}" for r in mine) + f" ms   {b:6.2f} MB  " + " ".join(f"{b/x:5.1f}" if x > 0.02 else "    -" for x in t) + " GB/s")
    for name in mine[0][1]:
        t = [r[1][name] for r in mine]; b = D.get(w, {}).get(name, 0)
        if max(t) > 0.5: print(f"   {name:20s} " + " ".join(f"{x:7.2f}" for x in t) + f" s   {b/1e3:7.1f} GB  " + " ".join(f"{b/1e3/x:5.1f}" for x in t) + " GB/s")
