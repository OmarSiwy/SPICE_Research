#!/usr/bin/env python3
"""Line G of KILL.md: the bend's rule, without corners, on circuits that no rule was tried on, by the whole error against a careful run.
Usage: unseen.py <circuit-spice with every model> <ngspice> [part of a name]    (needs numpy; SkyWater's kit in ~/.ciel/sky130A). `unseen.py check <circuit-spice>` reads the decks and runs nothing."""
import collections
import concurrent.futures
import os
import subprocess
import sys
import tempfile

ARGUMENTS, sys.argv = sys.argv, sys.argv[:1]
HERE = os.path.dirname(os.path.abspath(__file__))
KIT = f'.lib "{os.path.expanduser("~/.ciel/sky130A")}/libs.tech/ngspice/sky130.lib.spice" tt\n'
FIN = open(os.path.join(HERE, "../../tests/fixtures/frontend/asap7_rvt.pm")).read() + "\n"
B4 = ".model n nmos level=54 version=4.8 toxe=2.2n vth0=0.32 k1=0.35 u0=0.028 vsat=1.1e5\n.model p pmos level=54 version=4.8 toxe=2.3n vth0=-0.33 k1=0.36 u0=0.0095 vsat=0.9e5\n"
BIP = ".model q npn is=1e-16 bf=120 vaf=60 rb=80 re=1 rc=20 cje=40f cjc=25f tf=8p\n.model qp pnp is=1e-16 bf=60 vaf=40 rb=60 cje=60f cjc=40f tf=30p\n"
DIODE = ".model d d is=1e-14 rs=2 cjo=1p tt=1n\n"


def fins(count):
    text = [FIN, "vdd v 0 0.7", "vin i0 0 pulse(0 0.7 20p 20p 20p 230p 500p)"]
    for i in range(count):
        text += [f"mp{i} i{i + 1} i{i} v v pmos_rvt l=20n nfin=3", f"mn{i} i{i + 1} i{i} 0 0 nmos_rvt l=20n nfin=3", f"c{i} i{i + 1} 0 0.5f"]
    return "\n".join(text) + "\n"


# A name, its kind, the netlist and the tone, of which every source is a multiple.
CIRCUITS = [
    ("bipolar double balanced mixer", "mixer", BIP + "vcc c 0 5\nvb1 ba 0 1.5 sin(1.5 0.02 30meg)\nvb2 bb 0 1.5\nvl1 la 0 sin(3 0.15 100meg)\nvl2 lb 0 sin(3 -0.15 100meg)\nq1 e1 ba t q\nq2 e2 bb t q\nrt t 0 1k\n"
     "q3 oa la e1 q\nq4 ob lb e1 q\nq5 oa lb e2 q\nq6 ob la e2 q\nr1 c oa 1k\nr2 c ob 1k\nc1 oa ob 2p\n", "10meg"),
    ("passive mixer of four switches", "mixer", B4 + "vrf rf 0 sin(0.3 0.1 110meg)\nrs rf x 50\nvrg ry 0 0.3\nrg ry y 50\nvlp lp 0 sin(0.6 0.6 100meg)\nvln ln 0 sin(0.6 -0.6 100meg)\n"
     "m1 x lp a 0 n w=20u l=0.1u\nm2 x ln b 0 n w=20u l=0.1u\nm3 y lp b 0 n w=20u l=0.1u\nm4 y ln a 0 n w=20u l=0.1u\nra a 0 5k\nrb b 0 5k\nca a b 5p\n", "10meg"),
    ("single diode mixer", "mixer", DIODE + "v1 a 0 sin(0 0.6 10meg)\nv2 b a sin(0 0.05 11meg)\nr1 b c 50\nd1 c o d\nr2 o 0 500\nc2 o 0 100p\n", "1meg"),
    ("Dickson pump, four stages", "charge pump", DIODE + "vdd v 0 1.8\nvp cp 0 pulse(0 1.8 5n 1n 1n 48n 100n)\nvn cn 0 pulse(1.8 0 5n 1n 1n 48n 100n)\nd1 v a d\nd2 a b d\nd3 b c d\nd4 c e d\nd5 e o d\n"
     "c1 cp a 20p\nc2 cn b 20p\nc3 cp c 20p\nc4 cn e 20p\nco o 0 50p\nro o 0 200k\n", "10meg"),
    ("cross-coupled pump", "charge pump", B4 + "vdd v 0 1\nvp p 0 pulse(0 1 1n 0.2n 0.2n 9.8n 20n)\nvn q 0 pulse(1 0 1n 0.2n 0.2n 9.8n 20n)\nm1 a b v 0 n w=10u l=0.1u\nm2 b a v 0 n w=10u l=0.1u\nc1 p a 2p\nc2 q b 2p\n"
     "m3 o b a o p w=20u l=0.1u\nm4 o a b o p w=20u l=0.1u\nco o 0 10p\nro o 0 20k\n", "50meg"),
    ("bridge of four diodes", "rectifier", ".model d d is=1e-12 rs=0.1 cjo=20p\nv1 a b sin(0 10 1k)\nrg b 0 1meg\nd1 a o d\nd2 b o d\nd3 0 a d\nd4 0 b d\nc1 o 0 10u\nr1 o 0 1k\n", "1k"),
    ("voltage doubler", "rectifier", ".model d d is=1e-12 rs=0.5 cjo=5p\nv1 a 0 sin(0 5 50k)\nr0 a x 10\nc1 x y 100n\nd1 0 y d\nd2 y o d\nc2 o 0 100n\nr1 o 0 5k\n", "50k"),
    ("FinFET inverters, seven", "FinFET", fins(7), "2g"),
    ("FinFET amplifier", "FinFET", FIN + "vdd v 0 0.7\nvin i 0 sin(0.35 0.05 1g)\nri i g 1k\nm1 o g 0 0 nmos_rvt l=20n nfin=4\nr1 v o 8k\nc1 o 0 2f\n", "1g"),
    ("FinFET pair, overdriven", "FinFET", FIN + "vdd v 0 0.7\nvi a 0 sin(0.45 0.2 500meg)\nvj b 0 sin(0.45 -0.2 500meg)\nm1 x a t 0 nmos_rvt l=20n nfin=6\nm2 y b t 0 nmos_rvt l=20n nfin=6\nrt t 0 4k\nr1 v x 6k\nr2 v y 6k\nc1 x 0 3f\nc2 y 0 3f\n", "500meg"),
    ("common emitter amplifier", "bipolar", BIP + "vcc c 0 9\nvin i 0 sin(0 0.02 1meg)\nci i b 10n\nr1 c b 47k\nr2 b 0 10k\nq1 o b e q\nrc c o 4.7k\nre e 0 1k\nce e 0 10n\nco o l 1n\nrl l 0 10k\n", "1meg"),
    ("class AB follower", "bipolar", BIP + "vcc c 0 5\nvee f 0 -5\nvin i 0 sin(0 2 1meg)\nvu u i 0.6\nvd i w 0.6\nq1 c u o q 20\nq2 f w o qp 20\nrl o 0 200\ncl o 0 100p\n", "1meg"),
    ("long-tailed pair as a sine shaper", "bipolar", BIP + "vcc c 0 5\nvin i 0 sin(2 0.08 10meg)\nvb b 0 2\nq1 x i s q\nq2 y b t q\nre s t 60\nr1 s 0 2k\nr2 t 0 2k\nr3 c x 1k\nr4 c y 1k\nc4 y 0 2p\n", "10meg"),
    ("ECL inverter under a clock", "bipolar", BIP + "vee f 0 -5.2\nvin i 0 pulse(-1.75 -0.9 0.5n 0.3n 0.3n 2.2n 5n)\nvr r 0 -1.3\nq1 a i s q\nq2 b r s q\nrs s f 780\nr1 0 a 220\nr2 0 b 245\nq3 0 a o q\nq4 0 b p q\nr3 o f 2k\nr4 p f 2k\nc3 o 0 1p\n", "200meg"),
    ("stage with a transformer", "coils", BIP + "vcc c 0 5\nvin i 0 sin(0.72 0.02 1meg)\nri i b 100\nq1 k b 0 q 5\nl1 c k 20u\nl2 s 0 5u\nk1 l1 l2 0.98\nrp c k 5k\ncp k 0 200p\nrl s 0 200\n", "1meg"),
    ("flyback converter", "coils", ".model sw nmos level=1 vto=1.5 kp=20m lambda=0.01 rd=0.05 rs=0.05 cgso=1n cgdo=0.2n\n.model d d is=1e-10 rs=0.05 cjo=50p tt=5n\nvin v 0 12\nvg g 0 pulse(0 8 1u 50n 50n 3u 10u)\nrg g gg 10\n"
     "m1 x gg 0 0 sw w=1m l=1u\nl1 v x 50u\nl2 0 y 50u\nk1 l1 l2 0.99\nrs1 x z 100\ncs1 z 0 200p\nd1 y o d\nc1 o 0 22u\nr1 o 0 20\n", "100k"),
    ("two coupled resonators", "coils", "v1 a 0 sin(0 1 1meg)\nr1 a b 50\nl1 b c 100u\nc1 c 0 253p\nl2 d 0 100u\nk1 l1 l2 0.03\nc2 d 0 253p\nr2 d 0 50k\n", "1meg"),
    ("track and hold", "sampler", B4 + "vin i 0 sin(0.4 0.3 10meg)\nrs i a 50\nvck k 0 pulse(0 1.2 1n 0.1n 0.1n 6n 12.5n)\nm1 a k h 0 n w=10u l=0.1u\nch h 0 1p\ne1 o 0 h 0 1\nro o x 1k\ncx x 0 1p\n", "10meg"),
    ("gate of two transistors, sampled", "sampler", B4 + "vdd v 0 1.2\nvin i 0 sin(0.6 0.5 100meg)\nvck k 0 pulse(0 1.2 0.1n 50p 50p 0.55n 1.25n)\nvkn kn 0 pulse(1.2 0 0.1n 50p 50p 0.55n 1.25n)\nm1 i k h 0 n w=4u l=0.1u\nm2 i kn h v p w=8u l=0.1u\nch h 0 200f\n", "100meg"),
    ("crystal beside its resonance", "high Q", "v1 a 0 sin(0 1 10meg)\nr1 a b 100\nlm b c 8.4m\ncm c d 0.03p\nrm d o 20\ncp b o 5p\nco o 0 20p\nro o 0 1k\n", "10meg"),
    ("tank of Q 200 behind a square wave", "high Q", "v1 a 0 pulse(0 1 0 2n 2n 498n 1u)\nr1 a b 200k\nl1 b 0 10u\nc1 b 0 2.533n\nrp b 0 12.6k\n", "1meg"),
    ("class D half bridge", "class D", ".model sn nmos level=1 vto=1 kp=40m lambda=0.01 cgso=0.5n cgdo=0.1n\n.model sp pmos level=1 vto=-1 kp=40m lambda=0.01 cgso=0.5n cgdo=0.1n\nvdd v 0 12\nvs s 0 sin(0 0.6 50k)\nvt t 0 pulse(-1 1 0 0.98u 0.98u 20n 2u)\n"
     "b1 q 0 v='6-6*tanh(200*(v(s)-v(t)))'\nrq q g 20\nm1 x g v v sp w=2m l=1u\nm2 x g 0 0 sn w=1m l=1u\nl1 x o 20u\nc1 o 0 220n\nr1 o m 8\nvm m 0 6\n", "50k"),
    ("class E stage", "class D", ".model sn nmos level=1 vto=1 kp=60m lambda=0.01 cgso=0.2n cgdo=0.05n rd=0.1\nvdd v 0 5\nvg g 0 pulse(0 4 0 3n 3n 47n 100n)\nrg g gg 5\nm1 x gg 0 0 sn w=1m l=1u\nlc v x 10u\ncs x 0 180p\nl1 x y 1.6u\nc1 y o 220p\nr1 o 0 25\n", "10meg"),
    ("SkyWater inverters, five", "SkyWater", KIT + "vdd v 0 1.8\nvin i0 0 pulse(0 1.8 0.2n 0.1n 0.1n 4.9n 10n)\n" + "".join(f"xp{i} i{i + 1} i{i} v v sky130_fd_pr__pfet_01v8 w=2 l=0.15\nxn{i} i{i + 1} i{i} 0 0 sky130_fd_pr__nfet_01v8 w=1 l=0.15\nc{i} i{i + 1} 0 5f\n" for i in range(5)), "100meg"),
    ("SkyWater common source", "SkyWater", KIT + "vdd v 0 1.8\nvin i 0 sin(0.75 0.03 10meg)\nri i g 1k\nx1 o g 0 0 sky130_fd_pr__nfet_01v8 w=5 l=0.5\nr1 v o 10k\nc1 o 0 100f\n", "10meg"),
    ("SkyWater pair and mirror", "SkyWater", KIT + "vdd v 0 1.8\nva a 0 sin(0.9 0.05 10meg)\nvb b 0 0.9\nib t 0 100u\nx1 x a t 0 sky130_fd_pr__nfet_01v8 w=5 l=0.5\nx2 o b t 0 sky130_fd_pr__nfet_01v8 w=5 l=0.5\n"
     "x3 x x v v sky130_fd_pr__pfet_01v8 w=5 l=0.5\nx4 o x v v sky130_fd_pr__pfet_01v8 w=5 l=0.5\nco o 0 200f\nro o 0 1meg\n", "10meg"),
    ("junction FET amplifier", "other", ".model j njf vto=-2 beta=1m lambda=0.01 cgs=2p cgd=1p is=1e-14\nvdd v 0 15\nvin i 0 sin(0 0.3 1meg)\nri i g 1k\nj1 d g s j\nrd v d 3k\nrs s 0 500\ncs s 0 1n\nrl d 0 100k\ncl d 0 5p\n", "1meg"),
    ("amplifier at its slew rate", "other", "v1 a 0 sin(0 1 100k)\nr1 a m 10k\nr2 m o 10k\nb1 0 x i='20u*tanh(v(m)*-50)'\nrx x 0 10meg\ncx x 0 50p\ne1 o 0 x 0 1\n", "100k"),
    ("tripler of two diodes", "other", DIODE + "v1 a 0 sin(0 2 10meg)\nr1 a b 200\nd1 b 0 d\nd2 0 b d\nc1 b c 10p\nl1 c 0 2.8u\nr2 c 0 3k\nc2 c 0 5p\n", "10meg"),
    ("line behind a clamp", "other", DIODE + "v1 a 0 pulse(0 3 1n 0.5n 0.5n 9n 20n)\nr1 a b 25\nt1 b 0 c 0 z0=50 td=2n\nr2 c 0 300\nvc k 0 2\nd1 c k d\nc2 c 0 1p\n", "50meg"),
]


def judge(case):
    import numpy as np

    import built
    import rules

    name, kind, deck, tone = case
    program, other = ARGUMENTS[1:3]
    period = 1 / rules.number(tone)
    turns = rules.corners(deck, rules.PERIODS * period)
    waves = {}
    for steps, options in ((3200, rules.CAREFUL), (1600, rules.CAREFUL), (50, ""), (100, ""), (200, "")):
        waves[steps] = rules.transient(program, deck, period / steps, rules.PERIODS * period, options)
    names = waves[3200][0]
    truth = rules.harmonics(waves[3200][1], period, "cubic, integral", turns)
    nodes = [at for at in names.values() if abs(truth[1:, at]).max() > 5e-4]
    keys = [next(key for key, at in names.items() if at == node) for node in nodes]
    size = abs(truth[1:, nodes]).max(axis=0)
    sure = abs(rules.harmonics(waves[1600][1], period, "cubic, integral", turns)[:, nodes] - truth[:, nodes]) / size / 3
    theirs = {}
    for steps, options in ((3200, rules.CAREFUL), (50, ""), (100, ""), (200, "")):
        try:
            found, rows = rules.transient(other, deck, period / steps, rules.PERIODS * period, options)
            by = {key if key.startswith("v(") else f"v({key})": at for key, at in found.items()}
            theirs[steps] = rules.harmonics(rows, period, "cubic, integral" if steps == 3200 else "lines, 200", turns)[:, [by[key] for key in keys]]
        except Exception:  # noqa: BLE001
            pass    # it has no such model, or no answer: then ours at half the steps alone says how sure the truth is
    if 3200 in theirs:
        sure = np.maximum(sure, abs(theirs[3200] - truth[:, nodes]) / size)
    distortion = lambda table: 100 * np.sqrt((abs(table[2:]) ** 2).sum(axis=0)) / abs(table[1])  # noqa: E731
    lines = []
    for steps in (50, 100, 200):
        rows = waves[steps][1]
        today = rules.harmonics(rows, period, "lines, 200", None)[:, nodes]
        rules.bends = built.STEPWISE
        bend = rules.harmonics(rows, period, "bend, integral", np.array([-1.0]))[:, nodes]
        errors = [abs(table - truth[:, nodes]) / size for table in (today, bend)]
        whole = [float(np.median(np.sqrt((one**2).sum(axis=0)))) for one in errors]
        ng = float(np.median(np.sqrt(((abs(theirs[steps] - truth[:, nodes]) / size) ** 2).sum(axis=0)))) if steps in theirs else float("nan")
        good = sure.max(axis=0) < 2e-4
        excess = (errors[1] - errors[0])[:, good]
        true = distortion(truth[:, nodes])
        points = (abs(distortion(bend) - true) - abs(distortion(today) - true))[good]
        plain = (abs(truth[1, nodes]) >= size * (1 - 1e-12))[good]
        lines.append({"name": name, "kind": kind, "steps": steps, "sure": float(np.median(np.sqrt((sure**2).sum(axis=0)))), "today": whole[0], "bend": whole[1], "ngspice": ng, "nodes": len(nodes), "good": int(good.sum()),
                      "excess": float(excess.max()) if excess.size else 0.0, "over": int((excess > 1e-3).sum()), "asked": int(excess.size),
                      "points": float(points[plain].max()) if plain.any() else 0.0, "points_odd": float(points[~plain].max()) if (~plain).any() else 0.0})
    return lines


def mean_by_kind(rows, value):
    import math
    kinds = collections.defaultdict(list)
    for row in rows:
        kinds[row["kind"]].append(math.log(value(row)))
    return math.exp(sum(sum(own) / len(own) for own in kinds.values()) / len(kinds))


if __name__ == "__main__":
    if ARGUMENTS[1] == "check":
        for name, _, deck, tone in CIRCUITS:
            with tempfile.NamedTemporaryFile("w", suffix=".cir") as file:
                file.write(f"trial\n{deck}.tran 1n 1u\n.end\n")
                file.flush()
                done = subprocess.run([ARGUMENTS[2], "check", file.name], capture_output=True, text=True)
                print(name, "ok" if done.returncode == 0 else done.stderr, done.stderr.count("warning"))
        sys.exit()
    chosen = [case for case in CIRCUITS if len(ARGUMENTS) < 4 or ARGUMENTS[3] in case[0]]
    rows = []
    print(f"{'circuit':36} {'kind':12} steps {'sure':>8} {'today':>9} {'ngspice':>9} {'bend':>9}   over  | nodes judged, harmonics over 1e-3, the most | THD, points further, of the others")
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        waiting = [(case, pool.submit(judge, case)) for case in chosen]
        for case, one in waiting:
            try:
                for r in one.result():
                    r["counts"] = r["sure"] < 0.1 * r["today"]
                    rows.append(r)
                    print(f"{r['name']:36} {r['kind']:12} {r['steps']:5} {r['sure']:8.1e} {r['today']:9.2e} {r['ngspice']:9.2e} {r['bend']:9.2e} {r['bend'] / r['today']:6.3f}{' ' if r['counts'] else '?'} | {r['good']}/{r['nodes']} {r['over']}/{r['asked']} {r['excess']:.1e} | {r['points']:.3f} {r['points_odd']:.3f}", flush=True)
            except Exception as why:  # noqa: BLE001
                print(f"{case[0]:36} no answer: {why!r}", flush=True)
    for steps in (50, 100, 200):
        own = [r for r in rows if r["steps"] == steps and r["counts"]]
        with_ng = [r for r in own if r["ngspice"] > 0]
        worst = max(own, key=lambda r: r["bend"] / r["today"])
        print(f"{steps:4}: {len(own)} circuits of {len({r['kind'] for r in own})} kinds count; 1. the mean {mean_by_kind(own, lambda r: r['bend'] / r['today']):.3f}; 2. the worst {worst['bend'] / worst['today']:.3f} {worst['name']}; "
              f"3. harmonics over 1e-3 {sum(r['over'] for r in rows if r['steps'] == steps)}, the most {max(r['excess'] for r in rows if r['steps'] == steps):.2e}; 4. THD {max(r['points'] for r in rows if r['steps'] == steps):.4f}, where the first is not the largest {max(r['points_odd'] for r in rows if r['steps'] == steps):.4f}; "
              f"over ngspice's {mean_by_kind(with_ng, lambda r: r['bend'] / r['ngspice']):.3f} on {len(with_ng)}")
