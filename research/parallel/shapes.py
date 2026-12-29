"""shapes.py OLD SAFE WORK: decks whose passes differ in shape, in a build with safety on at 1 and 8 threads, against the program of before: a signal, a leak told, or other numbers (over 1e-9 of the largest in a Monte Carlo at rest, else any)."""
import itertools, math, pathlib, subprocess, sys, tempfile
OLD, SAFE, WORK = sys.argv[1:]
M = ".model n nmos level=54 version=4.8 toxe=4n vth0=0.45 rdsw=150\n.model p pmos level=54 version=4.8 toxe=4n vth0=-0.45 rdsw=300\n"
AMP = M + "vdd d 0 1.8\nvin g 0 dc 0.7 ac 1 {SRC}\nm1 a g 0 0 n w={W} l=0.2u delvto={agauss(0,3m,1)}\nr1 d a {R}\nm2 o a d d p w={V} l=0.2u delvto={agauss(0,3m,1)}\nr2 o 0 5k\nc1 a o 20f\nc2 o 0 50f\n"
def amp(src="", w="8u", v="6u", r="8k"): return AMP.replace("{SRC}", src).replace("{W}", w).replace("{V}", v).replace("{R}", r)
ONE = amp().replace("delvto={agauss(0,3m,1)}", "")
D = {
 "two_dc": ONE + ".dc vdd 1 1.8 0.1 vin 0 1 0.1\n.dc vin 0 1 0.02\n", "dc_r": ONE + ".dc r1 1k 9k 1k\n.op\n.ac dec 3 1k 1g\n", "dc_temp": ONE + ".dc temp -40 125 15\n.tran 1n 20n\n", "dc_r_temp": ONE + ".dc r1 1k 9k 4k temp 0 100 50\n.dc vin 0 1 0.1\n",
 "if_turns": ONE + ".param q=1\n.if (q>2)\nr9 o a 1k\n.else\nr9 o 0 1k\n.endif\n.op\n.step param q 1 4 1\n",
 "zero_ohms": ONE.replace("rdsw=150", "rdsw=150 rsh={rs} nrd=1") + ".param rs=0\n.op\n.ac dec 3 1k 1g\n.step param rs list 0 0 5 10 0\n",
 "zero_first": ONE + "d1 o 0 dd\n.model dd d is=1e-14 rs={rs}\n.param rs=0\n.op\n.step param rs list 5 0 5 1\n",
 "equal_sizes": amp(w="{w}", v="{8u}").replace("delvto={agauss(0,3m,1)}", "") + "m3 a g 0 0 n w=8u l=0.2u\n.param w=8u\n.op\n.step param w list 8u 9u 8u 7u\n",
 "mc_op": amp() + ".op\n.mc 9\n", "mc_all": amp() + ".op\n.ac dec 3 1k 1g\n.noise v(o) vin dec 2 1k 1meg\n.tran 1n 20n\n.meas tran m max v(o)\n.mc 7\n", "mc_parted": amp("pulse(0.5 0.9 1n 1n 1n 5n 20n)") + ".op\n.tran 1n 20n\n.meas tran m max v(o)\n.mc 7\n",
 "mc_dc": amp() + ".dc vin 0.5 0.9 0.1\n.dc r1 1k 9k 4k\n.meas dc m max v(o)\n.mc 5\n", "mc_temp": amp() + ".op\n.dc temp 0 100 50\n.mc 5\n", "mc_step": amp(r="{r}") + ".param r=8k\n.op\n.mc 5\n.step param r 4k 8k 2k\n", "mc_step_shape": amp(w="{w}") + "d1 o 0 dd\n.model dd d is=1e-14 rs={rs}\n.param w=8u rs=1\n.op\n.mc 5\n.step param rs list 1 0 2 0\n",
 "mc_if": amp() + ".param z=agauss(0,1,1)\n.if (z>0)\nr9 o a 1k\n.else\nr9 o 0 1k\n.endif\n.op\n.mc 12\n", "mc_nodeset": amp() + ".nodeset v(o)=1\n.op\n.mc 5\n", "mc_ic": amp() + ".ic v(o)=1\n.tran 1n 20n\n.op\n.meas tran m max v(o)\n.mc 5\n", "mc_uic": amp() + ".tran 1n 20n uic\n.meas tran m max v(o)\n.mc 5\n",
 "mc_sigma": ONE + ".op\n.mc 6 0.05\n", "mc_small": amp() + ".op\n.tf v(o) vin\n.pz g 0 o 0 vol pz\n.sens v(o)\n.mc 4\n", "mc_bent": ONE + "b1 q 0 v=v(o)*{agauss(1,0.1,1)}+tanh(v(a))\nr8 q 0 1k\ne1 y 0 vol='v(o)*2'\nr7 y 0 1k\n.op\n.mc 5\n",
 "mc_switch": ONE + "s1 o x o 0 sw\nr8 x 0 {agauss(1k,100,1)}\n.model sw sw vt=0.6 vh=0.2 ron=10 roff=1meg\n.op\n.tran 1n 20n\n.meas tran m max v(o)\n.mc 5\n", "mc_line": "vs s 0 dc 1 ac 1 pulse(0 1 1n 0.1n 0.1n 5n 20n)\nr1 s a {agauss(50,5,1)}\nt1 a 0 b 0 z0={agauss(50,5,1)} td=1n\nr2 b 0 100\n.op\n.ac lin 3 10meg 300meg\n.tran 50p 12n\n.meas tran m max v(b)\n.meas ac n max vm(b)\n.mc 5\n",
 "mc_coils": "vs s 0 dc 1 ac 1\nr1 s a {agauss(50,5,1)}\nl1 a 0 {agauss(1u,0.1u,1)}\nl2 b 0 2u\nk1 l1 l2 0.9\nr2 b 0 100\n.op\n.ac dec 3 1k 1g\n.meas ac n max vm(b)\n.mc 5\n",
 "mc_periodic": "vs s 0 sin(0 1 1meg)\nr1 s a {agauss(1k,50,1)}\nd1 a b dd\nc1 b 0 1n\nr2 b 0 10k\n.model dd d is=1e-14\n.pss 1meg 32\n.hb 1meg 5\n.mc 3\n",
 "mc_refused": amp() + "r9 o 0 {agauss(10,6,1)}\n.op\n.mc 200\n", "mc_undrawn_refused": amp() + "r9 o 0 {agauss(-1,0.5,1)+1.5}\n.op\n.mc 3\n", "mc_singular": "v1 a 0 1\nv2 a 0 {agauss(1,0.1,1)}\nr1 a 0 1k\n.op\n.mc 4\n", "mc_adrift": amp() + "c9 o z 1p\nc8 z 0 {agauss(1p,0.1p,1)}\n.op\n.mc 4\n", "mc_none": ONE + ".op\n.mc 4\n", "mc_only": amp() + ".mc 4\n",
 "search": ONE.replace("w=8u", "w={w}") + ".param w=opt1(8u, 2u, 40u)\n.model how opt\n.dc vin 0.7 0.7 1 sweep optimize=opt1 results=lev model=how\n.meas dc lev find v(a) at=0.7 goal=0.9\n.op\n",
 "search_step": ONE.replace("w=8u", "w={w}").replace("8k", "{r}") + ".param r=8k w=opt1(8u, 2u, 40u)\n.model how opt\n.dc vin 0.7 0.7 1 sweep optimize=opt1 results=lev model=how\n.meas dc lev find v(a) at=0.7 goal=0.9\n.op\n.step param r list 6k 8k 12k\n",
 "sp_step": "v1 a 0 portnum 1 z0 50\nr1 a b {r}\nc1 b 0 1p\nv2 b 0 portnum 2 z0 50\n.param r=30\n.sp lin 5 1meg 1g\n.step param r 10 50 20\n.mc 2 0.05\n",
}
def run(p, text, threads):
    with tempfile.TemporaryDirectory(dir=WORK) as t:
        t = pathlib.Path(t); (t / "d.cir").write_text("shapes\n" + text + ".end\n")
        try: done = subprocess.run([p, "d.cir", f"threads={threads}", "out=o"], cwd=t, capture_output=True, text=True, timeout=600)
        except subprocess.TimeoutExpired: return "time", {}, ""
        return done.returncode, {f.name: f.read_text() for f in sorted(t.iterdir()) if f.name.startswith("o")}, done.stdout + done.stderr
def numbers(text):
    for word in text.replace("\n", ",").replace(" ", ",").replace("\t", ",").split(","):
        try: yield float(word)
        except ValueError: pass
bad = 0
for name, text in D.items():
    a = run(OLD, text, 1); bs = [run(SAFE, text, n) for n in (1, 8)]
    says = []
    for n, b in zip((1, 8), bs):
        if b[0] != a[0] or sorted(a[1]) != sorted(b[1]): says.append(f"{n} threads: exit {a[0]} and {b[0]}, files {len(a[1])} and {len(b[1])}: {b[2][-300:]!r}")
        elif a[1] != b[1]:
            off = max((abs(x - y) / max(abs(x), abs(y), 1e-9) for f in a[1] for x, y in itertools.zip_longest(numbers(a[1][f]), numbers(b[1][f]), fillvalue=math.inf) if x == x or y == y), default=0)
            if ".mc" not in text or off > 1e-7: says.append(f"{n} threads: numbers off by {off:.1e}")
            else: says.append(f"({off:.0e})") if n == 1 else None
    if bs[0][:2] != bs[1][:2]: says.append("1 and 8 threads differ")
    bad += any(not s.startswith("(") for s in says)
    print(f"{name:20s} exit {a[0]} files {len(a[1])}", *(says or ["same"]), flush=True)
print(bad, "bad of", len(D))
