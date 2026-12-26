"""The gate (or base) behind 1 pF, the rest at ground or behind 1k with 1p: the mean of the gate over the last fifth, and of the drain; ours and ngspice as typed, and ngspice at a tenth of the step."""
import sys,tempfile
from circuits import run
from concurrent.futures import ThreadPoolExecutor
F={"m1":("m1 d g 0 0 x w=10u l=1u",".model x nmos level=1 vto=0.7 kp=100u tox=20n cgso=.3n cgdo=.3n cj=.5m"),"m2":("m1 d g 0 0 x w=10u l=1u",".model x nmos level=2 vto=0.7 kp=100u tox=20n nsub=1e16 cgso=.3n cgdo=.3n"),
"m2x":("m1 d g 0 0 x w=10u l=1u",".model x nmos level=2 vto=0.7 kp=100u tox=20n nsub=1e16 xqc=0.4"),"m3":("m1 d g 0 0 x w=10u l=1u",".model x nmos level=3 vto=0.7 kp=100u tox=20n nsub=1e16 cgso=.3n cgdo=.3n"),
"m6":("m1 d g 0 0 x w=10u l=1u",".model x nmos level=6 vto=0.7 kc=100u tox=20n nsub=1e16 cgso=.3n cgdo=.3n"),"m9":("m1 d g 0 0 x w=10u l=1u",".model x nmos level=9 vto=0.7 kp=100u tox=20n nsub=1e16"),
"bsim1":("m1 d g 0 0 x w=10u l=1u",".model x nmos level=4 vfb=-0.8 phi=0.7 k1=0.6 muz=500 tox=0.02 cgso=.3n cgdo=.3n vdd=5 xpart=0"),"bsim2":("m1 d g 0 0 x w=10u l=1u",".model x nmos level=5 vfb=-0.8 phi=0.7 k1=0.6 mu0=500 tox=0.02 vdd=5 vgg=5 vbb=5"),
"bsim3":("m1 d g 0 0 x w=10u l=0.5u",".model x nmos level=8 version=3.3.0 vth0=0.5 tox=5n"),"bsim3cap2":("m1 d g 0 0 x w=10u l=0.5u",".model x nmos level=8 version=3.3.0 vth0=0.5 tox=5n capmod=2 xpart=1"),
"bsim4":("m1 d g 0 0 x w=5u l=0.2u",".model x nmos level=54 version=4.8.2 toxe=2n vth0=0.4"),"bsim4nqs":("m1 d g 0 0 x w=5u l=0.2u",".model x nmos level=54 version=4.8.2 toxe=2n vth0=0.4 trnqsmod=1"),
"soi":("m1 d g 0 0 x w=5u l=0.2u",".model x nmos level=10 version=4.4 tox=3n vth0=0.4"),"soi58":("m1 d g 0 0 0 x w=5u l=0.2u",".model x nmos level=58 tox=3n vth0=0.4"),
"jfet":("j1 d g 0 x",".model x njf vto=-1.5 beta=1m cgs=.5p cgd=.3p"),"jfet2":("j1 d g 0 x",".model x njf level=2 vto=-1.5 beta=1m cgs=.5p cgd=.3p"),"mesa2":("z1 d g 0 x l=1u w=20u",".model x nmf level=2"),"mesa3":("z1 d g 0 x l=1u w=20u",".model x nmf level=3"),"mesa4":("z1 d g 0 x l=1u w=20u",".model x nmf level=4"),
"hfet5":("z1 d g 0 x l=1u w=20u",".model x nhfet level=5"),"hfet6":("z1 d g 0 x l=1u w=20u",".model x nhfet level=6"),"vdmos":("m1 d g 0 x",".model x vdmos nchan vto=1 kp=0.01 cgdmax=1p cgdmin=.1p cgs=1p"),
"npn":("q1 d g 0 x",".model x npn cje=1p cjc=1p tf=50p tr=1n is=1e-20"),"vbic":("q1 d g 0 0 x",".model x npn level=4 is=1e-20 ibei=1e-22 cje=1p cjc=1p tf=50p"),"hicum":("q1 d g 0 0 x",".model x npn level=8 c10=1e-34 qp0=1e-14 cjei0=1e-13 cjci0=1e-13 t0=5p"),
"diode":("d1 g 0 x",".model x d is=1e-20 cjo=1p tt=1n"),"mespmf":("z1 d g 0 x",".model x pmf vto=-1.5 cgs=.3p cgd=.05p"),"hvmos":("m1 d g 0 0 x w=10u l=1u",".model x nmos level=73 tox=20n"),"hisim2":("m1 d g 0 0 x w=5u l=0.2u",".model x nmos level=68")}
def one(n):
    e,c=F[n]; hi,lo,bias=(1.0,-1.0,0) if n[0]=="m" and n[1:2].isdigit() or n[0] in"bsv" and n!="vbic" or n[:2]=="hv" or n[:3]=="his" else (0,-1.5,-.8)
    B=f"vg a 0 pulse({lo} {hi} 0.5n 0.05n 0.05n 1n 3n)\ncc a g 1p\nrg g b 10k\nvb b 0 {bias}\nrd d 0 1k\ncd d 0 0.1p\n{e}\n{c}\n"; m=lambda r,k:sum((x[k]+y[k])/2*(y[0]-x[0]) for x,y in zip(r,r[1:]) if x[0]>=120e-9)/max(1e-30,sum(y[0]-x[0] for x,y in zip(r,r[1:]) if x[0]>=120e-9))
    v="v(g)","v(a)" if n=="diode" else "v(d)"; out=[]
    for step in ("",f" 0 2p"):
        with tempfile.TemporaryDirectory(dir="/dev/shm") as d:
            for tool in "on":
                P,said,_=run(tool,f"t\n{B}.tran 0.02n 150n{step}\n.end\n",d,tool)
                if P is None: return n+": "+" ".join(said.split())[:220]
                k=[0]+[P[1].index(x) for x in v]; out.append([[x[i] for i in k] for x in P[2]])
    a,b,fa,fb=out; return f"{n:10} mean of the gate: ours {m(a,1):8.4f} ngspice {m(b,1):8.4f} | step 2 ps {m(fa,1):8.4f} {m(fb,1):8.4f} || drain {m(a,2):8.5f} {m(b,2):8.5f} | {m(fa,2):8.5f} {m(fb,2):8.5f}"
W=sys.argv[1:] or list(F)
with ThreadPoolExecutor(6) as x:
    for l in x.map(one,W): print(l,flush=True)
