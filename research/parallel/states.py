"""Does a run of a Monte Carlo that starts at the answer of the undrawn circuit stand in the state it finds from nothing?

    python3 states.py <circuit-spice of before, from nothing> <circuit-spice, from the undrawn circuit> [kind or deck.cir ...]

Circuits that have, or may have, more than one operating point, each drawn RUNS times (100) at three spreads: every transistor's threshold, or
the elements of those without transistors. Of every run both programs give all nodes, and today's once more at reltol 1e-9: the careful run.
A deck of your own is taken at rest with its elements 2% off (`.mc RUNS 0.02`) and its transistors' widths by `sigma` thousandths.
`other`: runs in which some node of the two is over 20 mV apart, so another state or a wrong point; `from nothing` and `from the point`: the
furthest any node of the others is from its careful run; last how far the node that spreads most spreads, in volts.
WORK names the folder for the decks.
"""
import concurrent.futures, os, pathlib, re, resource, subprocess, sys, tempfile

RUNS = int(os.environ.get("RUNS", "100"))
WORK = pathlib.Path(os.environ.get("WORK") or tempfile.mkdtemp(prefix="states-"))
CARDS = """.model n nmos level=54 version=4.8 toxe=2n toxp=2n toxm=2n vth0=0.4 k1=0.5 u0=0.035 vsat=9e4 rdsw=150 ndep=3e17 voff=-0.1 eta0=0.03
.model p pmos level=54 version=4.8 toxe=2n toxp=2n toxm=2n vth0=-0.4 k1=0.5 u0=0.012 vsat=8e4 rdsw=300 ndep=3e17 voff=-0.1 eta0=0.03
.model qn npn is=1e-16 bf=100 vaf=50 br=2 rb=100 re=2 rc=20
.model qp pnp is=1e-16 bf=50 vaf=30 br=2 rb=100 re=2 rc=20
.model dd d is=1e-15
.subckt inv a y v w=1u
mp y a v v p w={2*w} l=0.1u D
mn y a 0 0 n w={w} l=0.1u D
.ends
.subckt nand a b y v
mp1 y a v v p w=2u l=0.1u D
mp2 y b v v p w=2u l=0.1u D
mn1 y a m 0 n w=2u l=0.1u D
mn2 m b 0 0 n w=2u l=0.1u D
.ends
.subckt pass a b g gn v
mn a g b 0 n w=1u l=0.1u D
mp a gn b v p w=1u l=0.1u D
.ends
.param vdd=1.2
vdd v 0 {vdd}
"""
LATCH = "x1 a b v inv w={w1}\nx2 b a v inv w=1u\n"
SRAM = "x1 q qb v inv w=0.3u\nx2 qb q v inv w=0.3u\nma bl wl q 0 n w=0.3u l=0.1u D\nmb blb wl qb 0 n w=0.3u l=0.1u D\n"
SCHMITT = "vin in 0 {vi}\nmp1 pm in v v p w=4u l=0.1u D\nmp2 out in pm v p w=4u l=0.1u D\nmn2 out in nm 0 n w=2u l=0.1u D\nmn1 nm in 0 0 n w=2u l=0.1u D\n" \
    "mp3 0 out pm v p w=4u l=0.1u D\nmn3 v out nm 0 n w=2u l=0.1u D\n"
HYSTERESIS = "vb bias 0 0.6\nvip ip 0 {0.7+vi}\nvin in 0 0.7\nmt t bias 0 0 n w=4u l=0.2u D\nm1 a ip t 0 n w=4u l=0.2u D\nm2 b in t 0 n w=4u l=0.2u D\n" \
    "mp1 a b v v p w={wc} l=0.2u D\nmp2 b a v v p w={wc} l=0.2u D\nmd1 a a v v p w=2u l=0.2u D\nmd2 b b v v p w=2u l=0.2u D\n"
BETA = "m1 g1 g1 0 0 n w=2u l=0.5u D\nm2 g2 g1 s 0 n w=8u l=0.5u D\nrs s 0 5k\nm3 g1 g2 v v p w=4u l=0.5u D\nm4 g2 g2 v v p w=4u l=0.5u D\nm5 o g2 v v p w=4u l=0.5u D\nro o 0 20k\n"
KICK = "mk1 k g1 0 0 n w=1u l=0.5u D\nrk v k 200k\nmk2 g2 k 0 0 n w=1u l=0.5u D\n"
BANDGAP = "vcc c 0 2.5\nq1 0 0 e1 qp\nq2 0 0 e2 qp 8\nr1 y e2 5k\nm3 x g c c p w=10u l=1u D\nm4 y g c c p w=10u l=1u D\nm5 o g c c p w=10u l=1u D\nr2 o e3 50k\nq3 0 0 e3 qp\nrx x e1 1\n" \
    "mt t bn 0 0 n w=2u l=1u D\nvbn bn 0 0.6\nma ga x t 0 n w=10u l=0.5u D\nmb g y t 0 n w=10u l=0.5u D\nmc ga ga c c p w=4u l=0.5u D\nmd g ga c c p w=4u l=0.5u D\n"
SCR = "vs s 0 {vs}\nrl s a 1k\nqa1 b g a qp\nqa2 g b 0 qn\nrg g a 20k\nrb b 0 20k\n"
RING = lambda n: "".join(f"x{k} n{k} n{(k + 1) % n} v inv\n" for k in range(n))
CML = "vb bias 0 0.6\nmt t bias 0 0 n w=8u l=0.2u D\nmh h ck t 0 n w=8u l=0.1u D\nms s ckb t 0 n w=8u l=0.1u D\nvck ck 0 {ck}\nvckb ckb 0 {1.2-ck}\nr1 v a 1.5k\nr2 v b 1.5k\nm1 a b h 0 n w=8u l=0.1u D\n" \
    "m2 b a h 0 n w=8u l=0.1u D\nm3 a d s 0 n w=8u l=0.1u D\nm4 b db s 0 n w=8u l=0.1u D\nvd d 0 1.2\nvdb db 0 0.9\n"
SHIFTER = "vh h 0 1.8\nvi i 0 {vi}\nx1 i ib v inv\nmn1 o ib 0 0 n w=2u l=0.15u D\nmn2 ob i 0 0 n w=2u l=0.15u D\nmp1 o ob h h p w=0.5u l=0.15u D\nmp2 ob o h h p w=0.5u l=0.15u D\n"
FLOP = "vd d 0 {d}\nvc c 0 {c}\nx0 c cb v inv\nx1 d a cb c v pass\nx2 a b v inv\nx3 b f v inv\nx4 f a c cb v pass\nx5 b g c cb v pass\nx6 g q v inv\nx7 q h v inv\nx8 h g cb c v pass\n"
AMP = "vip ip 0 0.7\niref bb 0 10u\nm8 bb bb v2 v2 p w=10u l=0.5u D\nm5 t bb v2 v2 p w=20u l=0.5u D\nm7 out bb v2 v2 p w=80u l=0.5u D\nv2 v2 0 1.8\nm1 d1 inn t v2 p w=40u l=0.5u D\n" \
    "m2 d2 ip t v2 p w=40u l=0.5u D\nm3 d1 d1 0 0 n w=10u l=0.5u D\nm4 d2 d1 0 0 n w=10u l=0.5u D\nm6 out d2 0 0 n w=40u l=0.18u D\n"
REGULATOR = "vin i 0 1.8\nvr r 0 0.6\nvb bn 0 0.6\nmt t bn 0 0 n w=4u l=0.5u D\nma x r t 0 n w=8u l=0.3u D\nmb g fb t 0 n w=8u l=0.3u D\nmc x x i i p w=4u l=0.3u D\nmd g x i i p w=4u l=0.3u D\n" \
    "mo o g2 i i p w=400u l=0.18u D\nme g2 g i i p w=4u l=0.3u D\nmf g2 bn 0 0 n w=2u l=0.5u D\nr1 o fb 20k\nr2 fb 0 20k\nrl o 0 200\n"
STRONGARM = "vck ck 0 {ck}\nvip ip 0 {0.6+vi}\nvin in 0 0.6\nmt t ck 0 0 n w=8u l=0.1u D\nm1 x ip t 0 n w=4u l=0.1u D\nm2 y in t 0 n w=4u l=0.1u D\nm3 a b x 0 n w=4u l=0.1u D\nm4 b a y 0 n w=4u l=0.1u D\n" \
    "m5 a b v v p w=4u l=0.1u D\nm6 b a v v p w=4u l=0.1u D\nm7 a ck v v p w=2u l=0.1u D\nm8 b ck v v p w=2u l=0.1u D\n"
# An N-shaped current whose load line cuts it three times; the draws are of the load and of the source.
TUNNEL = "vs s 0 {agauss(1,DRAW,1)}\nrl s a {agauss(1k,DRAW*1k,1)}\nb1 a 0 i=1m*(3.2*v(a)^3-4.6*v(a)^2+1.9*v(a))\n"
FLIPS = "vs s 0 {agauss(5,DRAW*5,1)}\nr1 s c1 {agauss(1k,DRAW*1k,1)}\nr2 s c2 {agauss(1k,DRAW*1k,1)}\nq1 c1 b1 0 qn\nq2 c2 b2 0 qn\nr3 c1 b2 {agauss(20k,DRAW*20k,1)}\nr4 c2 b1 {agauss(20k,DRAW*20k,1)}\n"

KINDS = {
    "latch": LATCH + ".param w1=1u\n", "latch_skewed": LATCH + ".param w1=3u\n", "latch_nodeset": LATCH + ".param w1=1u\n.nodeset v(a)=1.2 v(b)=0\n",
    "sram_hold": SRAM + "vwl wl 0 0\nvbl bl 0 1.2\nvblb blb 0 1.2\n", "sram_read": SRAM + "vwl wl 0 1.2\nvbl bl 0 1.2\nvblb blb 0 1.2\n",
    "sram_write": SRAM + "vwl wl 0 1.2\nvbl bl 0 0\nvblb blb 0 1.2\n", "sram_half": SRAM + "vwl wl 0 0.5\nvbl bl 0 0.4\nvblb blb 0 1.2\n",
    **{f"schmitt_{k:02d}": SCHMITT + f".param vi={k / 20}\n" for k in range(6, 19)},
    **{f"hysteresis_{'m' if k < 0 else 'p'}{abs(k):02d}": HYSTERESIS + f".param vi={k}m wc=6u\n" for k in (-60, -30, -10, 0, 10, 30, 60)},
    "comparator_soft": HYSTERESIS + ".param vi=2m wc=1.5u\n",
    "beta_alone": BETA, "beta_kicked": BETA + KICK, "bandgap": BANDGAP, "bandgap_kicked": BANDGAP + "rk g 0 5meg\n",
    **{f"scr_{k}": SCR + f".param vs={k}\n" for k in (1, 3, 10, 30)}, "flip_flop_bipolar": FLIPS, "tunnel": TUNNEL,
    "ring_3": RING(3), "ring_5": RING(5), "ring_4": RING(4), "ring_even_nand": "x1 en n1 n2 v nand\nx2 n2 n3 v inv\nx3 n3 n4 v inv\nx4 n4 n1 v inv\nven en 0 1.2\n",
    "cml_hold": CML + ".param ck=1.2\n", "cml_sample": CML + ".param ck=0\n", "cml_middle": CML + ".param ck=0.6\n",
    **{f"shifter_{n}": SHIFTER + f".param vi={v}\n" for n, v in (("low", 0), ("middle", 0.5), ("high", 1.2))},
    **{f"flop_d{d}c{c}": FLOP + f".param d={1.2 * d} c={1.2 * c}\n" for d in (0, 1) for c in (0, 1)}, "flop_middle": FLOP + ".param d=0.6 c=0.55\n",
    "follower": AMP + "rfb out inn 1\n", "amp_open": AMP + "vinn inn 0 0.7\n", "amp_schmitt": AMP + "r1 inn 0 10k\nr2 inn out 10k\nrz inn v2 1meg\n",
    "regulator": REGULATOR, "strongarm_reset": STRONGARM + ".param ck=0 vi=0\n", "strongarm_on": STRONGARM + ".param ck=1.2 vi=0\n", "strongarm_on_10m": STRONGARM + ".param ck=1.2 vi=10m\n",
    "strongarm_middle": STRONGARM + ".param ck=0.45 vi=2m\n",
}


def deck(kind, sigma, tight):
    careful = ".options reltol=1e-9 vntol=1e-12 abstol=1e-18\n" if tight else ""
    if kind.endswith(".cir"):
        kept, runs = [], True
        for line in pathlib.Path(kind).read_text().splitlines():
            if not line.startswith("+"):
                runs = not re.match(r"\s*\.(tran|ac|dc|noise|op|end|save|print|plot|four|meas\w*|probe|pss|hb|ic|nodeset|options?|width)\b", line, re.I)
            if runs:
                kept.append(re.sub(r"\bw=([0-9.]+(e-?\d+)?[a-z]*)", rf"w={{\1*(1+agauss(0,{sigma}m,1))}}", line, flags=re.I) if line[:1] in "mM" else line)
        return "\n".join(kept) + f"\n.op\n.mc {RUNS} 0.02\n{careful}.end\n"
    lot = "" if "DRAW" in KINDS[kind] else f"delvto={{agauss(0,{sigma}m,1)}}"
    body = (CARDS + KINDS[kind]).replace("DRAW", str(sigma / 100)).replace(" D\n", f" {lot}\n")
    return f"{kind}\n{body}.op\n.mc {RUNS}\n{careful}.end\n"


def limits():
    resource.setrlimit(resource.RLIMIT_AS, (4 << 30, 4 << 30))


def table(program, text, name):
    """Per run the nodes' volts, by name; None where the program gives none."""
    with tempfile.TemporaryDirectory(dir=WORK) as folder:
        path = pathlib.Path(folder)
        (path / f"{name}.cir").write_text(text)
        try:
            done = subprocess.run([program, f"{name}.cir", "threads=1", "out=o"], cwd=folder, capture_output=True, text=True, timeout=300, preexec_fn=limits)
        except subprocess.TimeoutExpired:
            return None, "over 300 s"
        rows = [line.split(",") for line in (path / "o").read_text().splitlines()] if (path / "o").exists() else []
        if len(rows) != RUNS + 1:
            return None, (done.stdout + done.stderr).strip()[-300:]
        columns = [k for k, head in enumerate(rows[0]) if head.startswith("v(")]
        return [[float(row[k]) for k in columns] for row in rows[1:]], "between two states" if "balanced between" in done.stdout + done.stderr else ""


def judged(job):
    (old, new), kind, sigma = job
    name = pathlib.Path(kind).stem.replace(".", "_")
    a, said = table(old, deck(kind, sigma, False), name)
    b, other = table(new, deck(kind, sigma, False), name)
    c, _ = table(old, deck(kind, sigma, True), name)
    kind = name
    if a is None or b is None:
        return kind, sigma, None, f"today: {said or 'ok'}; point: {other or 'ok'}"
    if c is None:
        said += " no careful run"
    apart = lambda x, y: max(abs(p - q) for p, q in zip(x, y))
    broken = lambda x: any(p != p for p in x)
    other_state = [k for k in range(RUNS) if broken(a[k]) != broken(b[k]) or apart(a[k], b[k]) > 0.02]
    rest = [k for k in range(RUNS) if c and k not in other_state and apart(a[k], c[k]) < 0.02]
    spread = max(max(column) - min(column) for column in zip(*a))
    return kind, sigma, (len(other_state), max((apart(a[k], c[k]) for k in rest), default=float("nan")), max((apart(b[k], c[k]) for k in rest), default=float("nan")), spread), said


if __name__ == "__main__":
    programs, wanted = sys.argv[1:3], sys.argv[3:] or list(KINDS)
    jobs = [(programs, kind, sigma) for kind in wanted for sigma in ((3, 10, 30) if kind in KINDS else (10, 50))]
    print(f"{'circuit':20s} sigma  other  from nothing  from the point  spread of a node")
    totals = [0, 0]
    with concurrent.futures.ThreadPoolExecutor(int(os.environ.get("SIDE", "6"))) as pool:
        for kind, sigma, found, said in pool.map(judged, jobs):
            if found is None:
                print(f"{kind:20s} {sigma:3d} m  {said}", flush=True)
                continue
            totals[0] += RUNS
            totals[1] += found[0]
            print(f"{kind:20s} {sigma:3d} m  {found[0]:5d}  {found[1]:12.1e}  {found[2]:14.1e}  {found[3]:.3f}  {said}", flush=True)
    print(f"{totals[1]} of {totals[0]} runs in another state")
