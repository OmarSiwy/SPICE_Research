"""Four sizing problems and a harness that runs a list of points in circuit-spice and gives the measures of each.

A point is a row of sizes; a corner is one more run of it. The points of a deck stand in it as a tree of conditions over
the number of the point, and a `.step` walks the numbers, so a deck of 32 points is one process. An `.mc 1` stands in it because its table has every digit.
CIRCUIT names the program, WORK the folder for the decks, SIDE how many processes go at once.
"""
import concurrent.futures, math, os, pathlib, subprocess, tempfile
import numpy as np

HERE = pathlib.Path(__file__).resolve().parent
CIRCUIT = os.environ.get("CIRCUIT", str(HERE.parents[2] / "bin/main-230f9ee8/circuit-spice"))
WORK = pathlib.Path(os.environ.get("WORK") or tempfile.mkdtemp(prefix="parallel-"))
SIDE = int(os.environ.get("SIDE", "8"))
CHUNK = 32

# threshold shift and mobility factor of n and p, supply
CORNERS = {"tt": (0, 0, 1, 1, 1.8), "ss": (0.04, 0.04, 0.9, 0.9, 1.62), "ff": (-0.04, -0.04, 1.1, 1.1, 1.98),
           "sf": (0.04, -0.04, 0.9, 1.1, 1.8), "fs": (-0.04, 0.04, 1.1, 0.9, 1.8)}
CARDS = """.model nch nmos level=54 version=4.8 toxe=4n toxp=4n toxm=4n vth0={0.45+dn} k1=0.5 k2=0.01 u0={0.035*kn} ua=1e-10 ub=1e-18
+ vsat=9e4 rdsw=150 ndep=3e17 nfactor=1.3 voff=-0.1 eta0=0.03 pclm=0.8 pdiblc1=0.2 pdiblc2=2m pvag=0
+ cgso=0.3n cgdo=0.3n cjs=1m cjsws=0.2n cjswgs=0.2n dmcg=0.25u dmci=0.25u
.model pch pmos level=54 version=4.8 toxe=4n toxp=4n toxm=4n vth0={-0.45-dp} k1=0.55 k2=0.01 u0={0.009*kp} ua=1e-10 ub=1e-18
+ vsat=8e4 rdsw=300 ndep=3e17 nfactor=1.3 voff=-0.1 eta0=0.03 pclm=1 pdiblc1=0.2 pdiblc2=2m pvag=0
+ cgso=0.3n cgdo=0.3n cjs=1m cjsws=0.2n cjswgs=0.2n dmcg=0.25u dmci=0.25u
vdd vdd 0 {vsup}
vin inp 0 dc 0.7 ac 1 180
iref b 0 {ibias}
cl out 0 5p
lfb out inn 1g
cfb inn 0 1
"""
MILLER5 = """m8 b b vdd vdd pch w=10u l=0.5u
m5 t b vdd vdd pch w=20u l=0.5u
m7 out b vdd vdd pch w={2*w6} l=0.5u
m1 d1 inn t vdd pch w={w1} l={l1}
m2 d2 inp t vdd pch w={w1} l={l1}
m3 d1 d1 0 0 nch w=10u l={l1}
m4 d2 d1 0 0 nch w=10u l={l1}
m6 out d2 0 0 nch w={w6} l=0.18u
rz d2 z {1/(3meg*ibias*w6)}
cc z out {cc}
"""
MILLER12 = """m8 b b vdd vdd pch w=10u l={lb}
m5 t b vdd vdd pch w={w5} l={lb}
m7 out b vdd vdd pch w={w7} l={lb}
m1 d1 inn t vdd pch w={w1} l={l1}
m2 d2 inp t vdd pch w={w1} l={l1}
m3 d1 d1 0 0 nch w={w3} l={l3}
m4 d2 d1 0 0 nch w={w3} l={l3}
m6 out d2 0 0 nch w={w6} l={l6}
rz d2 z {rz}
cc z out {cc}
"""
FOLDED = """mb b b vdd vdd pch w=10u l={l0}
m0 t b vdd vdd pch w={w0} l={l0}
mpb bn b vdd vdd pch w=10u l={l0}
mnb bn bn 0 0 nch w={wnb} l={l3}
m1 f1 inn t vdd pch w={w1} l={l1}
m2 f2 inp t vdd pch w={w1} l={l1}
m3 f1 bn 0 0 nch w={w3} l={l3}
m4 f2 bn 0 0 nch w={w3} l={l3}
vcn vcn 0 {vcn}
vcp vcp 0 {vcp}
m5 c1 vcn f1 0 nch w={w5} l={l5}
m6 c2 vcn f2 0 nch w={w5} l={l5}
m7 e1 c1 vdd vdd pch w={w7} l={l7}
m8 e2 c1 vdd vdd pch w={w7} l={l7}
m9 c1 vcp e1 vdd pch w={w9} l={l9}
m10 c2 vcp e2 vdd pch w={w9} l={l9}
m11 out c2 vdd vdd pch w={w11} l={l11}
m12 out bn 0 0 nch w={w12} l={l12}
rz c2 z {rz}
cc z out {cc}
"""


class Problem:
    """`sizes`: name to (guess, least, most). `goals`: measure, side, goal, weight. `rooms`: transistor to (upper, lower) node: how far
    it stands above its saturation voltage is one more goal each, over 50 mV, weight 0.5."""

    def __init__(self, name, body, sizes, goals, rooms, corners):
        self.name, self.body, self.sizes, self.goals, self.rooms, self.corners = name, body, sizes, goals, rooms, corners
        self.names = list(sizes)
        self.guess, self.least, self.most = (np.array([sizes[k][i] for k in sizes]) for i in range(3))
        one = [(w, 1 if side == "<" else -1, goal) for _, side, goal, w in goals] + [(0.5, -1, 0.05) for _ in rooms]
        each = one * len(corners)
        self.weight, self.side, self.goal = (np.array([row[i] for row in each], float) for i in range(3))

    def misses(self, values):
        """Signed: a goal counts where its miss is above zero."""
        return self.weight * self.side * (values - self.goal) / np.abs(self.goal)

    def score(self, values):
        miss = self.misses(values)
        return np.where(np.isnan(miss).any(-1), np.inf, (np.maximum(miss, 0) ** 2).sum(-1))

    def run(self, points):
        """The measures of each point, corner after corner; not a number where one failed."""
        points = np.atleast_2d(points)
        cuts = [points[i:i + CHUNK] for i in range(0, len(points), CHUNK)]
        with concurrent.futures.ThreadPoolExecutor(SIDE) as pool:
            return np.concatenate(list(pool.map(self._deck, cuts)))

    def _deck(self, points):
        def chosen(values, k):
            """A tree of conditions over `k`."""
            if len(values) == 1:
                return "%.12g" % values[0]
            half = len(values) // 2
            return f"({k}<{half}?{chosen(values[:half], k)}:({chosen(values[half:], k + '-' + str(half))}))"
        corners = [CORNERS[c] for c in self.corners]
        lines = ["sizing", ".param point=0 corner=0"]
        lines += [f".param {n}={{{chosen(points[:, j], 'point')}}}" for j, n in enumerate(self.names)]
        lines += [f".param {n}={{{chosen([c[j] for c in corners], 'corner')}}}" for j, n in enumerate(("dn", "dp", "kn", "kp", "vsup"))]
        nodes = sorted({x for pair in self.rooms.values() for x in pair if x not in ("vdd", "0")})
        saved = "i(vdd) inoise_spectrum v(out) v(vdd) " + " ".join(f"v({x})" for x in nodes if x != "out") + " " + " ".join(f"@{m}[vdsat]" for m in self.rooms)
        text = "\n".join(lines) + "\n" + CARDS + self.body + f""".op
.ac dec 20 10 1g
.noise v(out) vin lin 1 10k 10k
.save {saved}
.meas ac gain find vdb(out) at=10
.meas ac fu when vdb(out)=0 fall=1
.meas ac pm find vp(out) when vdb(out)=0 fall=1
.meas noise nin find inoise_spectrum at=10k
.mc 1
.step param point list {' '.join(str(i) for i in range(len(points)))}
.step param corner list {' '.join(str(i) for i in range(len(corners)))}
.end
"""
        count = len(points) * len(corners)
        with tempfile.TemporaryDirectory(dir=WORK) as folder:
            (pathlib.Path(folder) / "deck.cir").write_text(text)
            done = subprocess.run([CIRCUIT, "deck.cir", "out=a", "threads=1"], cwd=folder, capture_output=True, text=True)
            files = [pathlib.Path(folder) / ("a" if k == 0 else f"a.{k + 1}") for k in range(count)]
            if done.returncode == 2 or not files[-1].exists():
                if len(points) == 1:  # a point the program refuses
                    if os.environ.get("LOUD"):
                        print(done.stderr[-800:])
                    return np.full((1, len(self.goal)), math.nan)
                half = len(points) // 2
                return np.concatenate([self._deck(points[:half]), self._deck(points[half:])])
            rows = [f.read_text().split() for f in files]
        table = {name: np.array([float(r[-1].split(",")[k]) if len(r) > 1 else math.nan for r in rows]) for k, name in enumerate(rows[0][0].split(","))}
        table["pm"], table["isup"] = np.degrees(table["pm"]), -table["i(vdd)"]
        level = lambda x: np.zeros(count) if x == "0" else table[f"v({x})"]
        columns = [table[g[0]] for g in self.goals] + [level(a) - level(b) - table[f"@{m}[vdsat]"] for m, (a, b) in self.rooms.items()]
        return np.stack(columns, -1).reshape(len(points), -1)


def goals(gain, fu, nin, isup):
    return [("gain", ">", gain, 4), ("fu", ">", fu, 1), ("pm", ">", 61, 20), ("nin", "<", nin, 1), ("isup", "<", isup, 20)]


u, p = 1e-6, 1e-12
FIVE = {"w1": (40*u, 10*u, 400*u), "l1": (0.5*u, 0.18*u, 2*u), "w6": (40*u, 5*u, 200*u), "cc": (1.5*p, 0.25*p, 5*p), "ibias": (10*u, 2*u, 50*u)}
TWELVE = {"w1": (40*u, 5*u, 400*u), "l1": (0.5*u, 0.18*u, 2*u), "w3": (10*u, 1*u, 100*u), "l3": (0.5*u, 0.18*u, 2*u), "w5": (20*u, 2*u, 200*u), "lb": (0.5*u, 0.18*u, 2*u),
          "w6": (40*u, 5*u, 400*u), "l6": (0.18*u, 0.18*u, 1*u), "w7": (80*u, 5*u, 800*u), "cc": (1.5*p, 0.25*p, 5*p), "rz": (800, 50, 10e3), "ibias": (10*u, 2*u, 50*u)}
FOLD = {"ibias": (10*u, 2*u, 50*u), "w0": (40*u, 5*u, 400*u), "l0": (0.5*u, 0.18*u, 2*u), "wnb": (5*u, 1*u, 50*u), "w1": (80*u, 10*u, 400*u), "l1": (0.3*u, 0.18*u, 1*u),
        "w3": (20*u, 2*u, 200*u), "l3": (0.5*u, 0.18*u, 2*u), "w5": (20*u, 2*u, 200*u), "l5": (0.3*u, 0.18*u, 1*u), "w7": (40*u, 4*u, 400*u), "l7": (0.5*u, 0.18*u, 2*u),
        "w9": (40*u, 4*u, 400*u), "l9": (0.3*u, 0.18*u, 1*u), "w11": (60*u, 6*u, 600*u), "l11": (0.18*u, 0.18*u, 1*u), "w12": (30*u, 3*u, 300*u), "l12": (0.5*u, 0.18*u, 2*u),
        "cc": (1.5*p, 0.25*p, 5*p), "rz": (800, 50, 10e3), "vcn": (0.95, 0.6, 1.4), "vcp": (0.75, 0.3, 1.2)}
ROOM = {"m1": ("t", "d1"), "m2": ("t", "d2"), "m4": ("d2", "0"), "m5": ("vdd", "t"), "m6": ("out", "0"), "m7": ("vdd", "out")}
ROOMF = {"m0": ("vdd", "t"), "m1": ("t", "f1"), "m2": ("t", "f2"), "m3": ("f1", "0"), "m4": ("f2", "0"), "m5": ("c1", "f1"), "m6": ("c2", "f2"),
         "m7": ("vdd", "e1"), "m8": ("vdd", "e2"), "m9": ("e1", "c1"), "m10": ("e2", "c2"), "m11": ("vdd", "out"), "m12": ("out", "0")}
ALL = {
    "miller5": Problem("miller5", MILLER5, FIVE, goals(80, 50e6, 40e-9, 295*u), {}, ["tt"]),
    "miller12": Problem("miller12", MILLER12, TWELVE, goals(90, 100e6, 30e-9, 295*u), ROOM, ["tt"]),
    "corners12": Problem("corners12", MILLER12, TWELVE, goals(85, 60e6, 35e-9, 295*u), ROOM, list(CORNERS)),
    "folded22": Problem("folded22", FOLDED, FOLD, goals(125, 120e6, 20e-9, 395*u), ROOMF, ["tt"]),
}

if __name__ == "__main__":
    best = np.array([[1.153777e-4, 9.505911e-7, 5.520349e-5, 1.445684e-12, 1.724039e-5]])  # the built search's, of research/sizing/optimize.cir
    found = ALL["miller5"].score(ALL["miller5"].run(best))[0]
    assert abs(found - 0.127948) < 2e-6, found  # its score there, and ngspice 47's
    print("miller5 at the best known", found)
    for problem in ALL.values():
        values = problem.run(np.stack([problem.guess] * 3))
        assert np.array_equal(values[0], values[2], equal_nan=True)
        print(problem.name, "guess", problem.score(values[:1]), np.array2string(values[0], precision=4, max_line_width=200))
