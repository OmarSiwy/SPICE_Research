"""inside.py <old driver> <new driver> <kind> <size>...: rule 9 of research/cleanup/README.md. Banks of BSIM4 drawn inside the condition of the replay (a transient, 500 transistors that can replay), small and large,
by how many are awake and where they lie: instructions new over old at one worker, and the bytes. kind: plain, or the words of the card that give it inner nodes, over which it is closed, as rgatemod=1.
The last column: instructions of the new one over those with bypass=none, half awake: 1 says that nothing replays, and that the line says nothing."""
import os, re, shutil, subprocess, sys, tempfile
PERF = shutil.which("perf")
AWAKE = {"none": lambda k: False, "1 in 256": lambda k: k % 256 == 77, "1 in 64": lambda k: k % 64 == 13, "1 in 8": lambda k: k % 8 == 3, "every other": lambda k: k % 2 == 0,
         "every other 64": lambda k: k // 64 % 2 == 0, "all but 1 in 64": lambda k: k % 64 != 13, "all": lambda k: True}
def deck(n, awake, closed):
    nodes = ["vdd", "hi"] + [f"s{k}" for k in range(7)]; E = ["vdc vdd 0 1.2", "vdc hi 0 1.2"]; X = []
    for k in range(7): E.append(f"vpulse s{k} 0 0 1.2 {5 + 7 * k}e-12 1.9e-10 1.9e-10 1e-11 4e-10")  # always on its way
    for k in range(n):
        nodes.append(f"d{k}"); E += [f"r d{k} vdd 10000", f"c d{k} 0 1e-15"]; X.append(f"m c d{k} {f's{k % 7}' if awake(k) else ('hi', '0')[k // 3 % 2]} 0 0 1")
    card = f"card c bsim4va {n} geometry l=1e-07 w=4e-07 ad=1e-13 as=1e-13 pd=1.3e-06 ps=1.3e-06 parameters type=1.0 toxe=1.8e-09 toxm=1.8e-09 toxp=1.5e-09 k1=0.5 k2=-0.1 rdsw=200.0" + ("" if closed == "plain" else " " + closed)
    return "\n".join([f"node {x}" for x in nodes] + [card] + E + X + ["tran 1e-11 8e-10", "watch d0 d13 d77", ""])
def run(p, text, *pins):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as d:
        open(d + "/a.txt", "w").write(text); q = subprocess.run([PERF, "stat", "-x,", "-o", d + "/s", "-e", "instructions:u", p, "a.txt", "o", "workers=1", "repeats=1", *pins], cwd=d, capture_output=True)
        t = open(d + "/o").read() if os.path.exists(d + "/o") else ""; assert "status complete" in t, (q.stderr[-200:], t[:200])
        return int(re.search(r"(?m)^(\d+),,instr", open(d + "/s").read())[1]), [l for l in t.split("\n") if l.startswith(("status", "steps", "row", "iterations"))]
old, new, kind = sys.argv[1:4]; worst = 0; differ = 0; count = 0
print("size".rjust(7), *(w.rjust(15) for w in AWAKE), "replays".rjust(9), flush=True)
for n in map(int, sys.argv[4:]):
    line = []
    for w, awake in AWAKE.items():
        text = deck(n, awake, kind); (a, x), (b, y) = run(old, text), run(new, text); count += 1; differ += x != y; worst = max(worst, b / a); line.append(f"{b / a:.4f}{'' if x == y else ' OTHER'}")
    print(str(n).rjust(7), *(v.rjust(15) for v in line), f"{run(new, deck(n, AWAKE['every other'], kind))[0] / run(new, deck(n, AWAKE['every other'], kind), 'bypass=none')[0]:9.3f}", flush=True)
print(f"{count} compared, {differ} different, 0 without an answer; greatest {worst:.4f}")
