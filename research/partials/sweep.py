"""sweep.py <card-slopes> <models folder> <out> [model...]: every parameter of a model switched on in turn over a sensible card, several values."""
import concurrent.futures as cf, re, subprocess, sys, os, tempfile
G="vto=0.4 kp=5e-5 gamma=0.5 phi=0.7 lambda=0.03 tox=2e-8 cgso=2e-10 cgdo=2e-10 cgbo=1e-10 cbd=2e-14 cbs=2e-14 is=1e-16 rsh=10"
MOS="w=10u l=2u ad=20p as=20p pd=20u ps=20u"
B={ # model: (its .va, element, type and level, base card)
 "mos1":("mos1","m1 d g s b x "+MOS,"nmos level=1",G),"mos2":("mos2","m1 d g s b x "+MOS,"nmos level=2",G+" nsub=1e16 nfs=1e11 delta=1 xj=3e-7 vmax=1e5"),
 "mos3":("mos3","m1 d g s b x "+MOS,"nmos level=3",G+" nsub=1e16 nfs=1e11 delta=1 xj=3e-7 vmax=1e5 theta=0.1 eta=0.5 kappa=0.3"),
 "mos6":("mos6","m1 d g s b x "+MOS,"nmos level=6","tox=2e-8 gamma=0.5 phi=0.7 vto=0.5 cgso=2e-10 cgdo=2e-10 cbd=2e-14 cbs=2e-14 is=1e-16"),"mos9":("mos9","m1 d g s b x "+MOS,"nmos level=9",G+" nsub=1e16 nfs=1e11 delta=1 xj=3e-7 vmax=1e5 theta=0.1 eta=0.5 kappa=0.3"),
 "bsim1":("bsim1","m1 d g s b x "+MOS,"nmos level=4","tox=0.02 vfb=-0.8 phi=0.7 k1=0.6 k2=0.05 muz=500 u0=0.05 u1=0.05 vdd=5 cgso=2e-10 cgdo=2e-10 js=1e-6 cj=1e-4 pb=0.8 mj=0.5 xpart=1 n0=1"),
 "bsim2":("bsim2","m1 d g s b x "+MOS,"nmos level=5","tox=0.02 vfb=-0.8 phi=0.7 k1=0.6 k2=0.05 mu0=500 vdd=5 vgg=5 vbb=-5 cgso=2e-10 cgdo=2e-10 js=1e-6 cj=1e-4 pb=0.8 mj=0.5 n0=1.2 vghigh=0.2 vglow=-0.15"),
 "bsim3":("bsim3","m1 d g s b x w=10u l=0.35u ad=20p as=20p pd=20u ps=20u","nmos level=8",""),
 "bsim4":("bsim4va","m1 d g s b x w=1u l=0.1u ad=0.2p as=0.2p pd=2u ps=2u","nmos level=14 version=4.8.2","toxe=1.8e-9 toxp=1.5e-9 toxm=1.8e-9 vth0=0.35 k1=0.5 u0=0.04 rdsw=150 cgso=1e-10 cgdo=1e-10 cj=1e-3"),
 "vdmos":("vdmos","m1 d g s x","vdmos","vto=2 kp=2 rd=0.05 rs=0.02 rg=3 rds=1e7 cgdmax=1n cgdmin=0.05n cgs=0.4n cjo=0.3n is=1p rb=0.02 lambda=0.01"),
 "gummel_poon":("gummel_poon","q1 d g s b x","npn","is=1e-16 bf=100 br=2 vaf=50 var=10 ikf=0.02 ikr=0.02 ise=1e-14 isc=1e-14 rb=100 rbm=10 re=1 rc=10 cje=1p cjc=0.5p cjs=0.5p tf=20p tr=1n xtf=2 vtf=2 itf=0.02 iss=1e-17"),
 "vbic":("vbic13_4t","q1 d g s b x","npn level=4","is=1e-16 ibei=1e-18 iben=1e-15 ibci=2e-17 ibcn=1e-15 rcx=10 rci=60 rbx=10 rbi=40 re=2 rs=20 rbp=40 vef=10 ver=4 ikf=2m ikr=2m ikp=2m cje=1e-13 cjc=2e-14 cjep=1e-13 cjcp=4e-13 tf=1e-11 tr=1e-10 qtf=0.4 xtf=20 vtf=2 itf=0.08 gamm=2e-11 vo=2 hrcf=2 qco=1e-12 avc1=2 avc2=15 td=2e-11 isp=1e-15 wsp=1 nfp=1"),
 "diode":("diode","d1 d s x","d","is=1e-14 rs=1 n=1.1 cjo=1p vj=0.8 m=0.4 tt=1n bv=2 ibv=1e-6"),"jfet":("jfet","j1 d g s x","njf","vto=-2 beta=1e-3 lambda=0.02 rd=10 rs=10 cgs=1p cgd=1p is=1e-14"),
 "jfet2":("jfet2","j1 d g s x","njf level=2","vto=-2 beta=1e-3 rd=10 rs=10 cgs=1p cgd=1p is=1e-14"),"mes":("mes","z1 d g s x","nmf level=1","vto=-1.5 beta=2e-3 alpha=2 b=0.3 lambda=0.03 rd=10 rs=10 cgs=1p cgd=0.2p is=1e-14"),
 "mesa":("mesa","z1 d g s x l=1u w=20u","nmf level=2",""),"hfet1":("hfet1","z1 d g s x l=1u w=20u","nhfet level=5",""),"hfet2":("hfet2","z1 d g s x l=1u w=20u","nhfet level=6",""),
 "soidd":("b3soidd","m1 d g s e x w=10u l=0.35u","nmos level=56","vth0=0.4 k1=0.5 tox=7n tsi=1e-7 tbox=4e-7 nch=1.7e17"),"soifd":("b3soifd","m1 d g s e x w=10u l=0.35u","nmos level=55","vth0=0.4 k1=0.5 tox=7n tsi=5e-8 tbox=4e-7 nch=1.7e17"),
}
VALUES="1 2 3 4 0.5 0.1 0.01 1e-3 1e-6 1e-9 1e-12 10 100 1e5 1e17 -1 -0.1 -0.01".split()
names=sys.argv[4:] or list(B); jobs=[]
for k in names:
    va,element,kind,base=B[k]; text=open(f"{sys.argv[2]}/{va}.va",errors="replace").read()
    ps=[p.lower() for p in dict.fromkeys(re.findall(r"parameter\s+(?:real|integer)\s+(\w+)",text)+re.findall(r"aliasparam\s+(\w+)",text)+(re.findall(r"^\s*`(?:MP|IP|BP)\w*\(\s*(\w+)",text,re.M)))]
    jobs.append((k,"-","-",f"{base}")); 
    for p in ps:
        rest=" ".join(w for w in base.split() if w.split("=")[0]!=p)
        jobs+=[(k,p,v,f"{rest} {p}={v}") for v in VALUES]
def one(j):
    k,p,v,card=j; _,element,kind,_=B[k]
    with tempfile.NamedTemporaryFile("w",suffix=".sp",delete=False) as f: f.write(f"* {k} {p} {v}\n{element}\nr1 d 0 1k\nr2 g 0 1k\nr3 s 0 1k\nr4 b 0 1k\nr5 e 0 1k\nv1 d 0 1\n.model x {kind} {card}\n.op\n.end\n")
    try: r=subprocess.run([sys.argv[1],f.name],capture_output=True,text=True,timeout=60)
    except subprocess.TimeoutExpired: return j,"late",""
    finally: os.unlink(f.name)
    return j,("died" if r.returncode else "refused" if r.stdout.startswith("refused") else "run"),r.stdout
with cf.ThreadPoolExecutor(14) as pool, open(sys.argv[3],"w") as out:
    for (k,p,v,_),how,text in pool.map(one,jobs):
        out.write(f"{k}\t{p}\t{v}\t{how}\t-\n")
        for l in text.splitlines():
            if l.startswith("wrong"): out.write(f"{k}\t{p}\t{v}\twrong\t{l}\n")
