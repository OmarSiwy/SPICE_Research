"""Circuits that people ask a period of: name: (deck, tone in hertz or a node and a guess, settled after so many periods)."""
N = ".model n nmos level=54 version=4.8 toxe=1.8e-9 vth0=0.35 u0=0.03 k1=0.5\n.model p pmos level=54 version=4.8 toxe=1.8e-9 vth0=-0.35 u0=0.01 k1=0.5\n"
M1 = ".model n1 nmos level=1 vto=0.7 kp=100u lambda=0.02 tox=20n cgso=0.2n cgdo=0.2n\n.model p1 pmos level=1 vto=-0.8 kp=40u lambda=0.03 tox=20n cgso=0.2n cgdo=0.2n\n"
B3 = ".model n3 nmos level=8 version=3.3.0 tox=7e-9 vth0=0.5 u0=400 k1=0.5\n.model p3 pmos level=8 version=3.3.0 tox=7e-9 vth0=-0.6 u0=130 k1=0.5\n"
Q = ".model q npn is=1e-15 bf=150 vaf=80 cje=1p cjc=0.5p tf=0.3n rb=50 re=0.5 rc=5\n.model qp pnp is=1e-15 bf=80 vaf=60 cje=1p cjc=0.6p tf=0.5n rb=50\n"
D = ".model d d is=1e-12 n=1.05 rs=0.2 cjo=20p tt=5n\n"
VD = ".model vd vdmos nchan vto=3 kp=10 rd=0.02 rs=0.01 rg=3 cgs=500p cgdmax=400p cgdmin=40p cjo=200p is=1e-12 rb=0.02\n"
def inv(i, a, b, v="v"): return f"mp{i} {b} {a} {v} {v} p w=2u l=0.1u\nmn{i} {b} {a} 0 0 n w=1u l=0.1u\n"
def inv1(i, a, b): return f"mp{i} {b} {a} v v p1 w=20u l=1u\nmn{i} {b} {a} 0 0 n1 w=10u l=1u\n"
def inv3(i, a, b): return f"mp{i} {b} {a} v v p3 w=4u l=0.35u\nmn{i} {b} {a} 0 0 n3 w=2u l=0.35u\n"
# name: (deck, tone in hertz or node and guess, settled after periods, model of charge)
C = {
 "half-wave rectifier": (D+"v1 a 0 sin(0 10 1k)\nd1 a o d\nc1 o 0 10u\nr1 o 0 1k\n", "1k", 200),
 "bridge rectifier": (D+"v1 a b sin(0 10 50)\nrg b 0 1meg\nd1 a o d\nd2 b o d\nd3 0 a d\nd4 0 b d\nc1 o 0 100u\nr1 o 0 1k\n", "50", 100),
 "voltage doubler": (D+"v1 a 0 sin(0 10 1k)\nc1 a b 1u\nd1 0 b d\nd2 b o d\nc2 o 0 1u\nr1 o 0 100k\n", "1k", 1500),
 "class AB follower": (Q+"vcc c 0 10\nvee e 0 -10\nv1 i 0 sin(0 3 10k)\nr1 c b1 5k\nr2 e b2 5k\nd1 b1 i dd\nd2 i b2 dd\n.model dd d is=1e-14\nq1 c b1 o q\nq2 e b2 o qp\nrl o 0 100\n", "10k", 20),
 "bipolar amplifier, coupled": (Q+"vcc v 0 12\nv1 i 0 sin(0 10m 10k)\nc1 i b 1u\nr1 v b 47k\nr2 b 0 10k\nrc v c 4.7k\nq1 c b e q\nre e 0 1k\nce e 0 10u\nc2 c o 1u\nrl o 0 10k\n", "10k", 3000),
 "bipolar Gilbert mixer": (Q+"vcc v 0 5\nvlp lp 0 sin(3 0.2 10meg)\nvln ln 0 sin(3 0.2 10meg 0 0 180)\nvrp rp 0 sin(1.8 5m 30meg)\nvrn rn 0 1.8\nr1 v op 1k\nr2 v on 1k\nq1 op lp a q\nq2 on ln a q\nq3 op ln b q\nq4 on lp b q\nq5 a rp t q\nq6 b rn t q\nrt t 0 1k\nc1 op 0 2p\nc2 on 0 2p\n", "10meg", 60),
 "diode ring mixer": (D+"vlo l 0 sin(0 1 10meg)\nrs l l1 50\nvrf r 0 sin(0 0.1 20meg)\nrr r r1 50\nd1 l1 a d\nd2 a r1 d\nd3 b l1 d\nd4 r1 b d\nra a 0 200\nrb b 0 200\nca a 0 10p\n", "10meg", 60),
 "Colpitts": (Q+"vcc v 0 5\nl1 v c 1u\nc1 c e 100p\nc2 e 0 400p\nq1 c b e q\nvb b 0 1.5\nre e 0 1k\n.ic v(c)=4\n", "v(c) 17.8meg", 400),
 "cross-coupled LC, BSIM4": (N+"vdd v 0 1\nl1 v a 2n\nl2 v b 2n\nr1 v a 400\nr2 v b 400\nc1 a 0 500f\nc2 b 0 500f\nm1 a b t 0 n w=20u l=0.1u\nm2 b a t 0 n w=20u l=0.1u\nit t 0 3m\n.ic v(a)=1.2 v(b)=0.8\n", "v(a) 4.8g", 400),
 "ring of 5, BSIM4": (N+"vdd v 0 1\n"+"".join(inv(i, f"x{i}", f"x{(i+1)%5}") for i in range(5))+"".join(f"c{i} x{i} 0 5f\n" for i in range(5))+".ic v(x0)=0\n", "v(x0) 3g", 60),
 "ring of 11, BSIM4": (N+"vdd v 0 1\n"+"".join(inv(i, f"x{i}", f"x{(i+1)%11}") for i in range(11))+"".join(f"c{i} x{i} 0 5f\n" for i in range(11))+".ic v(x0)=0\n", "v(x0) 1.4g", 60),
 "ring of 3, BSIM3": (B3+"vdd v 0 3.3\n"+"".join(inv3(i, f"x{i}", f"x{(i+1)%3}") for i in range(3))+"".join(f"c{i} x{i} 0 20f\n" for i in range(3))+".ic v(x0)=0\n", "v(x0) 1g", 60),
 "inverter chain of 4": (N+"vdd v 0 1\nv1 x0 0 pulse(0 1 0 50p 50p 450p 1n)\n"+"".join(inv(i, f"x{i}", f"x{i+1}") for i in range(4))+"cl x4 0 10f\n", "1g", 20),
 "inverter chain of 10": (N+"vdd v 0 1\nv1 x0 0 pulse(0 1 0 50p 50p 450p 1n)\n"+"".join(inv(i, f"x{i}", f"x{i+1}") for i in range(10))+"cl x10 0 10f\n", "1g", 20),
 "inverter chain of 20 with wires": (N+"vdd v 0 1\nv1 x0 0 pulse(0 1 0 50p 50p 950p 2n)\n"+"".join(inv(i, f"x{i}", f"y{i}")+f"r{i} y{i} x{i+1} 200\nc{i} x{i+1} 0 5f\n" for i in range(20)), "500meg", 20),
 "sampling switch, 20 fF": (N+"vi i 0 0.4\nvc c 0 pulse(0 1.2 0 1n 1n 48n 100n)\nm1 i c x 0 n w=2u l=0.1u\nc1 x 0 20f\nr1 x 0 10meg\n", "10meg", 30),
 "sample and hold, sine in": (N+"vi i 0 sin(0.4 0.3 1meg)\nvc c 0 pulse(0 1.2 0 5n 5n 90n 1u)\nm1 i c x 0 n w=10u l=0.1u\nc1 x 0 1p\n", "1meg", 30),
 "switched-capacitor resistor": (N+"vi i 0 0.5\nva a 0 pulse(0 1.2 0 10n 10n 430n 1u)\nvb b 0 pulse(0 1.2 500n 10n 10n 430n 1u)\nm1 i a x 0 n w=5u l=0.1u\nm2 x b o 0 n w=5u l=0.1u\nc1 x 0 1p\nc2 o 0 10p\nro o 0 10meg\n", "1meg", 200),
 "charge pump, diodes": (D.replace("cjo=20p tt=5n","cjo=0.1p")+"vd v 0 3\nva a 0 pulse(0 3 0 5n 5n 490n 1u)\nvb b 0 pulse(3 0 0 5n 5n 490n 1u)\nd0 v x1 d\nd1 x1 x2 d\nd2 x2 o d\nc1 x1 a 1n\nc2 x2 b 1n\nco o 0 10n\nro o 0 100k\n", "1meg", 2000),
 "buck, BSIM4 switch": (N+"vin in 0 1.8\nvg g 0 pulse(0 3 0 5n 5n 400n 1u)\nm1 in g sw 0 n w=2000u l=0.2u\nd1 0 sw dd\n.model dd d is=1e-9 rs=0.05 cjo=10p\nl1 sw out 2u\nc1 out 0 1u\nr1 out 0 5\n", "1meg", 200),
 "buck, synchronous BSIM4": (N+"vin in 0 1.2\nvg g 0 pulse(0 1.2 0 2n 2n 400n 1u)\nmp in2 g sw in2 p w=2000u l=0.1u\nvs in in2 0\nmn sw g 0 0 n w=1000u l=0.1u\nl1 sw out 2u\nc1 out 0 1u\nr1 out 0 5\n", "1meg", 200),
 "boost, VDMOS": (D+VD+"vin in 0 5\nvg gg 0 pulse(0 10 0 20n 20n 4u 10u)\nrg gg g 10\nl1 in d1 47u\nm1 d1 g 0 vd\nd1 d1 o d\nc1 o 0 10u\nr1 o 0 50\n", "100k", 400),
 "boost, VDMOS, BSIM-like diode snubbed": (D+VD+"vin in 0 5\nvg gg 0 pulse(0 10 0 20n 20n 4u 10u)\nrg gg g 10\nl1 in d1 47u\nm1 d1 g 0 vd\nrs d1 s 20\ncs s 0 1n\nd1 d1 o d\nc1 o 0 10u\nr1 o 0 50\n", "100k", 400),
 "flyback, coupled coils": (D+VD+"vin in 0 12\nvg gg 0 pulse(0 10 0 20n 20n 4u 10u)\nrg gg g 10\nl1 in d1 100u\nl2 0 s 25u\nk1 l1 l2 0.99\nm1 d1 g 0 vd\nrs d1 x 50\ncs x 0 1n\nd1 s o d\nc1 o 0 47u\nr1 o 0 20\n", "100k", 500),
 "buck, S switch": (D+".model sw sw vt=2.5 vh=0 ron=0.05 roff=1meg\nvin in 0 12\nvg g 0 pulse(0 5 0 10n 10n 4u 10u)\ns1 in s g 0 sw\nd1 0 s d\nl1 s o 47u\nc1 o 0 22u\nr1 o 0 5\n", "100k", 300),
 "class E": (VD+"vdd v 0 12\nvg gg 0 pulse(0 10 0 5n 5n 490n 1u)\nrg gg g 2\nlc v d1 50u\nm1 d1 g 0 vd\nc1 d1 0 1n\nl2 d1 x 10u\nc2 x o 3n\nr1 o 0 20\n", "1meg", 400),
 "level 1 CMOS inverter": (M1+"vdd v 0 5\nv1 a 0 pulse(0 5 0 5n 5n 495n 1u)\n"+inv1(1,"a","b")+"c1 b 0 100f\n", "1meg", 20),
 "level 1 amplifier": (M1+"vdd v 0 5\nv1 a 0 sin(1.2 50m 1meg)\nm1 b a 0 0 n1 w=10u l=1u\nr1 v b 20k\nc1 b 0 1p\n", "1meg", 30),
 "JFET level 1 amplifier": (".model j njf vto=-2 beta=1m lambda=0.01 cgs=3p cgd=1p is=1e-14\nvdd v 0 12\nv1 a 0 sin(0 0.2 1meg)\nrg a g 1k\nj1 d g s j\nrd v d 2k\nrs s 0 500\ncs s 0 1u\n", "1meg", 3000),
 "flip-flop divider, D by gates": (N+"vdd v 0 1\nvc c 0 pulse(0 1 0 50p 50p 450p 1n)\n"+inv(0,"c","cb")+
     "mt1 q3 cb a 0 n w=1u l=0.1u\nmt2 q3 c a v p w=2u l=0.1u\n"+inv(1,"a","b")+inv(2,"b","a2")+"mt3 a2 c a 0 n w=0.5u l=0.1u\nmt4 a2 cb a v p w=1u l=0.1u\n"+
     "mt5 b c q 0 n w=1u l=0.1u\nmt6 b cb q v p w=2u l=0.1u\n"+inv(3,"q","q3")+inv(4,"q3","q2")+"mt7 q2 cb q 0 n w=0.5u l=0.1u\nmt8 q2 c q v p w=1u l=0.1u\n.ic v(a)=0 v(q)=0\n", "500meg", 20),
 "op-amp macro, integrator": ("v1 i 0 sin(0 1 10k)\nr1 i m 10k\nc1 m o 10n\nr2 m o 10meg\ne1 x 0 0 m 1e5\nr3 x y 1k\nc3 y 0 10u\ne2 o 0 y 0 1\n", "10k", 20000),
 "current into a slow node": ("i1 0 x sin(0 1m 1meg)\nr1 x 0 1meg\nc1 x 0 1n\n", "1meg", 20000),
 "limiter, B source": ("v1 a 0 sin(0 1 1meg)\nb1 0 x i='1m*tanh(20*v(a))'\nr1 x 0 1k\nc1 x 0 10p\n", "1meg", 30),
 "transformer, tuned": ("v1 a 0 sin(0 1 1meg)\nrs a b 50\nl1 b 0 10u\nl2 c 0 10u\nk1 l1 l2 0.3\nc1 b 0 2.53n\nc2 c 0 2.53n\nrl c 0 1k\n", "1meg", 300),
}
