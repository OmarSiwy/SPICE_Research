"""fresh.py <label>=<program>...: circuits with edges that none of this was made with, each at .pss 128, 256 and 1024 against its own settled transient."""
from judge import *
import judge, collections
from battery import N, M1, B3, Q, D, VD, inv
S = ".model sw sw(vt=2.5 ron=0.05 roff=1meg)\n"; SS = ".model ss sw(vt=0.5 ron=500 roff=1e12)\n"
F = {
 "half bridge with dead time": (D+S+"vp p 0 24\nvn n 0 -24\nva a 0 pulse(0 5 0.2u 20n 20n 4.6u 10u)\nvb b 0 pulse(0 5 5.2u 20n 20n 4.6u 10u)\ns1 p x a 0 sw\ns2 x n b 0 sw\nd1 x p d\nd2 n x d\ncx x 0 200p\nl1 x y 47u\nc1 y 0 1u\nr1 y 0 8\n", "100k", 100),
 "two interleaved bucks": (D+S+"vin in 0 12\nva a 0 pulse(0 5 0 10n 10n 300n 1u)\nvb b 0 pulse(0 5 500n 10n 10n 300n 1u)\ns1 in x a 0 sw\ns2 in y b 0 sw\nd1 0 x d\nd2 0 y d\nl1 x o 4.7u\nl2 y o 4.7u\nc1 o 0 10u\nr1 o 0 2\n", "1meg", 200),
 "SEPIC, power MOS": (D+VD+"vin in 0 8\nvg gg 0 pulse(0 10 0 20n 20n 3u 10u)\nrg gg g 5\nl1 in a 47u\nm1 a g 0 vd\nc1 a b 4.7u\nl2 b 0 47u\nd1 b o d\nc2 o 0 22u\nr1 o 0 30\nrs1 a s1 30\ncs1 s1 0 1n\n", "100k", 600),
 "Cuk, S switch": (D+S+"vin in 0 10\nvg g 0 pulse(0 5 0 10n 10n 4u 10u)\nl1 in a 100u\ns1 a 0 g 0 sw\nc1 a b 2.2u\nd1 b 0 d\nl2 b o 100u\nc2 o 0 10u\nr1 o 0 10\n", "100k", 300),
 "two-to-one switched capacitor": (S+"vin in 0 10\nva a 0 pulse(0 5 0 5n 5n 480n 1u)\nvb b 0 pulse(0 5 500n 5n 5n 480n 1u)\ns1 in t a 0 sw2\ns2 t o b 0 sw2\ns3 u o a 0 sw2\ns4 u 0 b 0 sw2\n.model sw2 sw(vt=2.5 ron=0.5 roff=10meg)\nc1 t u 1u\nc2 o 0 1u\nr1 o 0 20\n", "1meg", 300),
 "staircase into a clipper": (D+"v1 a a1 pulse(0 1 1u 50n 50n 5.95u 10u)\nv2 a1 a2 pulse(0 1 2u 50n 50n 4.95u 10u)\nv3 a2 0 pulse(0 1 3u 50n 50n 950n 10u)\nr1 a b 1k\nd1 b 0 d\nc1 b 0 300p\nr2 b c 10k\nc2 c 0 1n\n", "100k", 60),
 "clocked latch, BSIM4": (N+"vdd v 0 1.2\nvc ck 0 pulse(0 1.2 0 30p 30p 470p 1n)\nvi ip 0 0.62\nvj in 0 0.6\nmt t ck 0 0 n w=4u l=0.1u\nm1 a ip t 0 n w=2u l=0.1u\nm2 b in t 0 n w=2u l=0.1u\nm3 op on a 0 n w=2u l=0.1u\nm4 on op b 0 n w=2u l=0.1u\nm5 op on v v p w=2u l=0.1u\nm6 on op v v p w=2u l=0.1u\nm7 op ck v v p w=2u l=0.1u\nm8 on ck v v p w=2u l=0.1u\nc1 op 0 5f\nc2 on 0 5f\n", "1g", 20),
 "pump of five diodes": (D.replace("cjo=20p tt=5n","cjo=0.5p")+"vd v 0 3\nva a 0 pulse(0 3 0 5n 5n 240n 500n)\nvb b 0 pulse(3 0 0 5n 5n 240n 500n)\nd0 v x1 d\nd1 x1 x2 d\nd2 x2 x3 d\nd3 x3 x4 d\nd4 x4 o d\nc1 x1 a 470p\nc2 x2 b 470p\nc3 x3 a 470p\nc4 x4 b 470p\nco o 0 1n\nro o 0 200k\n", "2meg", 3000),
 "a gate under three clocks, BSIM4": (N+"vdd v 0 1\nva a 0 pulse(0 1 0 40p 40p 960p 2n)\nvb b 0 pulse(0 1 130p 40p 40p 460p 1n)\nvc c 0 pulse(0 1 70p 20p 20p 230p 500p)\nmn1 o a x 0 n w=2u l=0.1u\nmn2 x b y 0 n w=2u l=0.1u\nmn3 y c 0 0 n w=2u l=0.1u\nmp1 o a v v p w=2u l=0.1u\nmp2 o b v v p w=2u l=0.1u\nmp3 o c v v p w=2u l=0.1u\nc1 o 0 5f\n"+inv(9,"o","q")+"c2 q 0 10f\n", "500meg", 20),
 "flyback without leakage": (D+S+"vin in 0 12\nvg g 0 pulse(0 5 0 20n 20n 4u 10u)\nl1 in a 100u\nl2 0 s 25u\nk1 l1 l2 0.9999\ns1 a 0 g 0 sw\nrs a x 50\ncs x 0 1n\nd1 s o d\nc1 o 0 47u\nr1 o 0 20\n", "100k", 600),
 "bipolar switch, saturated": (Q.replace("re=0.5 rc=5","re=0.5 rc=5 tr=20n")+"vcc c0 0 5\nv1 i 0 pulse(0 5 0 10n 10n 490n 1u)\nr1 i b 4.7k\nq1 c b 0 q\nr2 c0 c 1k\nc1 c 0 10p\n", "1meg", 30),
 "series resonance and a rectifier": (D+S+"vp p 0 24\nva a 0 pulse(0 5 0.1u 20n 20n 4.8u 10u)\nvb b 0 pulse(0 5 5.1u 20n 20n 4.8u 10u)\ns1 p x a 0 sw\ns2 x 0 b 0 sw\nd1 x p d\nd2 0 x d\ncx x 0 470p\nl1 x y 22u\nc1 y z 100n\nd3 z o d\nd4 o2 z d\nc2 o 0 10u\nc3 0 o2 10u\nr1 o o2 20\n", "100k", 400),
 "forward converter": (D+VD+"vin in 0 24\nvg gg 0 pulse(0 10 0 20n 20n 3u 10u)\nrg gg g 5\nl1 in a 500u\nl2 s 0 125u\nl3 0 r 500u\nk1 l1 l2 0.995\nk2 l1 l3 0.995\nk3 l2 l3 0.995\nm1 a g 0 vd\nd1 s y d\nd2 0 y d\nd3 0 rr d\nvr rr r2 0\nr9 r2 r 0.1\nlo y o 47u\nco o 0 22u\nro o 0 5\nrs a x 100\ncs x 0 470p\n", "100k", 400),
 "class D, ten pulses a turn": ("vt t 0 pulse(-1 1 0 2.499u 2.499u 2n 5.001u)\n"*0+"vt t 0 pulse(-1 1 0 4.99u 4.99u 10n 10u)\nvs s 0 sin(0 0.7 10k)\nb1 x 0 v='12*tanh(200*(v(s)-v(t)))'\nl1 x o 100u\nc1 o 0 1u\nr1 o 0 8\n", "10k", 30),
 "sampled filter, three switches": (SS+"vi i 0 sin(0.5 0.3 100k)\nva a 0 pulse(0 1 0 5n 5n 400n 1u)\nvb b 0 pulse(0 1 500n 5n 5n 400n 1u)\ns1 i x a 0 ss\ns2 x y b 0 ss\ns3 y 0 a 0 ss3\n.model ss3 sw(vt=0.5 ron=20k roff=1e12)\nc1 x 0 10p\nc2 y 0 50p\n", "100k", 50),
 "level 1 logic with long edges": (M1+"vdd v 0 5\nv1 a 0 pulse(0 5 0 200n 300n 200n 1u)\nmp1 b a v v p1 w=20u l=1u\nmn1 b a 0 0 n1 w=10u l=1u\nmp2 c b v v p1 w=20u l=1u\nmn2 c b 0 0 n1 w=10u l=1u\nc1 b 0 100f\nc2 c 0 1p\n", "1meg", 20),
}
# Damped and lighter than first drawn, where the transient itself took thousands of periods: the judge has to settle.
F["two interleaved bucks"] = (F["two interleaved bucks"][0].replace("l1 x o 4.7u", "l1 x xx 4.7u\nrl1 xx o 0.2").replace("l2 y o 4.7u", "l2 y yy 4.7u\nrl2 yy o 0.2").replace("c1 o 0 10u", "c1 o 0 2u"), "1meg", 400)
F["SEPIC, power MOS"] = (F["SEPIC, power MOS"][0].replace("c1 a b 4.7u", "c1 a bb 1u\nrd bb b 1").replace("c2 o 0 22u", "c2 o 0 4.7u").replace("l1 in a", "l1 in1 a") + "ri in in1 0.3\n", "100k", 800)
F["Cuk, S switch"] = (F["Cuk, S switch"][0].replace("c1 a b 2.2u", "c1 a bb 1u\nrd bb b 1").replace("c2 o 0 10u", "c2 o 0 2.2u").replace("l1 in a", "l1 in1 a") + "ri in in1 0.5\n", "100k", 800)
F["pump of five diodes"] = (F["pump of five diodes"][0], "2meg", 3000); F["forward converter"] = (F["forward converter"][0].replace("co o 0 22u", "co o 0 4.7u"), "100k", 300)
F["flyback without leakage"] = (F["flyback without leakage"][0].replace("c1 o 0 47u", "c1 o 0 10u"), "100k", 300); F["series resonance and a rectifier"] = (F["series resonance and a rectifier"][0].replace("10u\nc3 0 o2 10u", "2.2u\nc3 0 o2 2.2u") + "rz z 0 100k\n", "100k", 400)
def settled(n):
    "As judge.truth, by half of the periods and by all."
    tag = "fresh_" + re.sub(r"\W+", "_", n); path = f"{M}/truth/{tag}.pickle"
    if os.path.exists(path): return pickle.load(open(path, "rb"))
    text, tone, settle = F[n]; T = 1 / num(tone); found = []
    for many_ in (settle // 2, settle):
        plots, said, code = run(os.environ["BASE"], text + f".option reltol=1e-4\n.tran {T/2000:g} {many_*T:.9g} {(many_-1)*T:.9g} {T/2000:g}", f"truth/{tag}_{many_}", 1500, "8G")
        if not plots or "NOT COMPLETE" in said: return None
        found.append(wave(plots[0]))
    got = (found[1], off(found[0], found[1])[0]); pickle.dump(got, open(path, "wb")); return got
if __name__ == "__main__":
    progs = [a.split("=") for a in sys.argv[1:]]
    for n, t in zip(F, many(list(F), settled)): print(f"{n:36} truth {'NONE' if t is None else f'{t[1]:.1e}'}", flush=True)
    def one(job):
        n, (l, p), s = job; plots, said, code = run(p, F[n][0] + f".pss {F[n][1]} {s}", f"fresh/{l}_{re.sub(r'[^a-zA-Z0-9]+', '_', n)}_{s}"); t = settled(n)
        q = [q for q in plots if "Steady" in q[0]]
        if not q or "NOT COMPLETE" in said: return f"none({code})"
        told = ("t" + "".join(re.findall(r"(?:off|moves) by ([\d.]+)%", said)[:1])) if "not kept" in said or "steps half as long" in said else "u" if "could not be compared" in said else ""
        return "notruth" if t is None else f"{off(wave(q[0]), t[0])[0]:.0e}{told}/{len(q[0][2])-1}"
    jobs = [(n, tuple(p), s) for n in F for p in progs for s in (128, 256, 1024)]; got = dict(zip(jobs, many(jobs, one)))
    for n in F: print(f"{n:36}", *(" ".join(f"{got[n, tuple(p), s]:>14}" for s in (128, 256, 1024)) + " |" for p in progs), flush=True)
