#!/usr/bin/env python3
"""Operating-point baseline decks (pre-layout, BSIM4, the corpus's cards and gen.py's cell sizes).

usage: gen_op.py OUTDIR
  opchain_N.sp   one chain of N inverters, input held at 0 V (N = 50, 200, 1000, 2000, 10000)
  opchain_mid_N  the same with the input at 0.45 V (first stages in their high-gain region)
  latch2.sp      two cross-coupled inverters, no nodeset (three DC solutions)
  latch2_ns.sp   the same with a nodeset
  srlatch.sp     NAND2 set-reset latch in its hold state (S = R = 1), no nodeset
  latcharray_N   N independent cross-coupled pairs, no nodeset
"""
import sys
CARDS = """\
.model nch NMOS(LEVEL=54 TOXE=1.8e-9 TOXP=1.5e-9 TOXM=1.8e-9 VTH0=0.3 K1=0.5 K2=-0.1 VSAT=1.5e5 U0=300 UA=1e-9 UB=1e-18 UC=-4.6e-11 RDSW=200 NFACTOR=1.5 VOFF=-0.1 CDSC=0 CDSCD=0)
.model pch PMOS(LEVEL=54 TOXE=1.8e-9 TOXP=1.5e-9 TOXM=1.8e-9 VTH0=-0.35 K1=0.5 K2=-0.1 VSAT=1.2e5 U0=100 RDSW=400)
.subckt inv a y vdd vss
mp y a vdd vdd pch W=0.8u L=0.1u AD=0.2p AS=0.2p PD=2.1u PS=2.1u
mn y a vss vss nch W=0.4u L=0.1u AD=0.1p AS=0.1p PD=1.3u PS=1.3u
.ends
.subckt nand2 a b y vdd vss
mp1 y a vdd vdd pch W=0.8u L=0.1u AD=0.2p AS=0.2p PD=2.1u PS=2.1u
mp2 y b vdd vdd pch W=0.8u L=0.1u AD=0.2p AS=0.2p PD=2.1u PS=2.1u
mn1 y a x vss nch W=0.8u L=0.1u AD=0.2p AS=0.2p PD=2.1u PS=2.1u
mn2 x b vss vss nch W=0.8u L=0.1u AD=0.2p AS=0.2p PD=2.1u PS=2.1u
.ends
Vdd vdd 0 DC 1.0
"""
def w(path, title, lines, saves):
    open(path, "w").write(f"* {title}\n" + CARDS + "\n".join(lines) + "\n.save " + " ".join(f"v({s})" for s in saves) + "\n.tran 2p 100p\n.end\n")
def chain(n, vin):
    L = [f"Vin n0 0 DC {vin}"] + [f"Xs{i} n{i} n{i+1} vdd 0 inv" for i in range(n)]
    return L, sorted({f"n{k}" for k in (1, 2, 3, n // 2, n - 1, n)}, key=lambda s: int(s[1:]))
out = sys.argv[1]
for n in (50, 200, 1000, 2000, 10000):
    L, s = chain(n, 0); w(f"{out}/opchain_{n}.sp", f"op chain {n} stages vin=0", L, s)
    L, s = chain(n, 0.45); w(f"{out}/opchain_mid_{n}.sp", f"op chain {n} stages vin=0.45", L, s)
w(f"{out}/latch2.sp", "cross-coupled inverters, no nodeset", ["X1 q qb vdd 0 inv", "X2 qb q vdd 0 inv"], ["q", "qb"])
w(f"{out}/latch2_ns.sp", "cross-coupled inverters, nodeset", ["X1 q qb vdd 0 inv", "X2 qb q vdd 0 inv", ".nodeset v(q)=1 v(qb)=0"], ["q", "qb"])
w(f"{out}/srlatch.sp", "NAND2 SR latch in hold", ["Vs s 0 DC 1.0", "Vr r 0 DC 1.0", "X1 s qb q vdd 0 nand2", "X2 r q qb vdd 0 nand2"], ["q", "qb"])
for n in (100, 1000):
    L = []
    for i in range(n):
        L += [f"Xa{i} q{i} qb{i} vdd 0 inv", f"Xb{i} qb{i} q{i} vdd 0 inv"]
    w(f"{out}/latcharray_{n}.sp", f"{n} cross-coupled pairs, no nodeset", L, ["q0", "qb0", f"q{n-1}", f"qb{n-1}"])
print("ok")
