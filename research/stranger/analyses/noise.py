"""Random circuits' .noise at three temperatures each, by ours (1 and 16 threads) and ngspice 47: spectra and totals.
noise.py seed count; OURS, NG, KEEP as in circuits.py, AT one temperature for all. The limit is 1e-4 of the output's spectrum, the input's and the output's total.
noise.py hand: an RC, whose two totals have a closed form, by both programs. The input's total is not in the comparison: ngspice is 1.2e-3 off that form, ours exact."""
import os,random,re,subprocess,sys,tempfile
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__))); import compare as C
OURS=os.environ["OURS"]; NG=os.environ["NG"]; KEEP=os.environ.get("KEEP",".")
MODELS={"rm":".model rm r tc1={a} tc2={b}","dz1":".model dz1 d is=1e-14 rs=20 n=1.05 cjo=1p kf=1e-14 af=1.1 eg=1.11 xti=3","dz2":".model dz2 d is=1e-12 rs=5 trs1=1m bv=60",
 "qn":".model qn npn is=1e-16 bf=100 vaf=60 rb=100 re=2 rc=20 cje=1p cjc=0.5p tf=0.1n kf=1e-15 af=1.2 xtb=1.5","qp":".model qp pnp is=1e-16 bf=50 vaf=40 rb=200 rc=30 cje=1p cjc=0.5p",
 "n1":".model n1 nmos level=1 vto=0.6 kp=100u lambda=0.02 gamma=0.4 tox=10n cgso=0.3n cgdo=0.3n kf=1e-26 af=1 rd=20 rs=20","p1":".model p1 pmos level=1 vto=-0.6 kp=40u lambda=0.02 tox=10n cgso=0.3n cgdo=0.3n",
 "n14":".model n14 nmos level=14 version=4.8.2 vth0=0.4 toxe=2.5n u0=0.04 rdsw=150","n14b":".model n14b nmos level=14 version=4.8.2 vth0=0.4 toxe=2.5n u0=0.04 fnoimod=0 tnoimod=1 kf=1e-26"}
def deck(seed):
    r=random.Random(seed); f=lambda x:f"{x:.4g}"; N=["n%d"%i for i in range(1,r.randint(3,6))]; used=set(); L=["vdd vdd 0 3","vin in 0 dc %s ac 1"%f(r.uniform(.5,1.2))]; sub=False
    def use(m): used.add(m); return m
    def heat(): return r.choice(["","","",f" dtemp={f(r.uniform(-40,60))}",f" temp={f(r.uniform(-50,140))}"])
    def res(k,a,b,lo=2,hi=5):
        nonlocal sub
        v=f(10**r.uniform(lo,hi)); t=r.random(); more=heat()+r.choice(["","","",f" m={r.choice([2,3,0.5])}"])
        if t<.35: return f"r{k} {a} {b} {v}{more}"
        if t<.6: return f"r{k} {a} {b} {v} tc1={f(r.uniform(-3e-3,5e-3))} tc2={f(r.uniform(-1e-6,8e-6))}{more}"
        if t<.75: return f"r{k} {a} {b} {use('rm')} r={v}{more}"
        sub=True; return f"x{k} {a} {b} two r={v}"+r.choice([""," m=2"," m=3"])
    L.append(res("s","in",N[0],2,4))
    for i,n in enumerate(N):
        L.append(res(f"g{i}",n,"0",3.5,5))
        if i: L.append(res(f"n{i}",N[i-1],n,2,4.5))
        if r.random()<.5: L.append(f"c{i} {n} 0 {f(10**r.uniform(-13,-9))}")
    for j in range(r.randint(1,3)):
        k=r.choice("d d q q qp m m1 mp b b4".split()); a,b=r.choice(N),r.choice(N); h=heat(); o=f"o{j}"; mul=r.choice([""," m=2"])
        if k=="d": L+= [f"d{j} {a} e{j} {use(r.choice(['dz1','dz2']))}{h}{r.choice(['',' 2',' area=3'])if not h else ''}",f"rd{j} e{j} 0 {f(10**r.uniform(2.5,4))}"]; N.append(f"e{j}"); continue
        L.append(f"rl{j} {o} {'0' if k in('qp','mp') else 'vdd'} {f(10**r.uniform(3,4))}{heat()}"); L.append(f"rb{j} {a} b{j} {f(10**r.uniform(2,4))}")
        if k=="q": L+= [f"q{j} {o} b{j} e{j} {use('qn')}{h}{mul}",f"re{j} e{j} 0 {f(10**r.uniform(2,3.3))}"]
        elif k=="qp": L+= [f"q{j} {o} b{j} e{j} {use('qp')}{h}{mul}",f"re{j} vdd e{j} {f(10**r.uniform(2.7,3.7))}"]
        elif k in("m","m1"): L+= [f"m{j} {o} b{j} s{j} 0 {use('n1')} w=20u l=1u{h}{mul}",f"rq{j} s{j} 0 {f(10**r.uniform(1.5,3))}"]
        elif k=="mp": L+= [f"m{j} {o} b{j} s{j} vdd {use('p1')} w=40u l=1u{h}{mul}",f"rq{j} vdd s{j} {f(10**r.uniform(1.5,3))}"]
        else: L+= [f"m{j} {o} b{j} 0 0 {use('n14' if k=='b' else 'n14b')} w=5u l=0.2u{r.choice(['',' m=2'])}"]
        N.append(o)
    out=r.choice(N); other=r.choice([x for x in N if x!=out]); v=f"v({out})" if r.random()<.6 else f"v({out},{other})"
    if sub: L+= [".subckt two a b r=1k","r1 a m {r} tc1=2m","r2 m b {r/3} dtemp=20","cq m 0 1p",".ends"]
    L+= [MODELS[m].replace("{a}",f(r.uniform(-2e-3,4e-3))).replace("{b}",f(r.uniform(-1e-6,5e-6))) for m in sorted(used)]
    return L,v,[-55,150][r.random()<.5] if r.random()<.4 else round(r.uniform(-55,150),1),r
def text(L,v,t): return "\n".join(["noise",*L,".options reltol=1e-6 vntol=1e-10 abstol=1e-16",f".temp {t}",f".noise {v} vin dec 1000 1 1g",".end",""])
def go(tool,t,d,tag,th=1):
    p,o=f"{d}/{tag}.cir",f"{d}/{tag}.raw"; open(p,"w").write(t); cmd=[OURS,p,"out="+o,"format=raw",f"threads={th}"] if tool=="o" else [NG,"-b","-r",o,p]
    try: q=subprocess.run(cmd,capture_output=True,text=True,timeout=120,cwd=d)
    except subprocess.TimeoutExpired: return None,None,"TIMEOUT",b""
    spec,tot=None,None
    for name,vs,rows in C.raw(o):
        k={re.sub(r"^v\((.*)\)$",r"\1",x.lower()):i for i,x in enumerate(vs)}
        if "onoise_spectrum" in k and rows: spec=[(abs(x[0]),abs(x[k["onoise_spectrum"]]),abs(x[k["inoise_spectrum"]])) for x in rows]
        for a,b in (("onoise_total","inoise_total"),("v(onoise_total)","v(inoise_total)")):
            if a in k and rows: tot=(abs(rows[-1][k[a]]),abs(rows[-1][k[b]]))
    return spec,tot,q.stdout+q.stderr,(open(o,"rb").read() if os.path.exists(o) else b"")
def one(seed):
    L,v,t,r=deck(seed); out=[]
    for temp in ([float(os.environ["AT"])] if "AT" in os.environ else (t,round(r.uniform(-55,150),1),r.choice([27,85,-40,125]))):
        x=text(L,v,temp)
        with tempfile.TemporaryDirectory(dir="/dev/shm") as d: a,ta,sa,ba=go("o",x,d,"a"); _,_,_,bb=go("o",x,d,"a",16); n,tn,sn,_=go("n",x,d,"n")
        m=""
        if ba!=bb: m+=" BYTES"
        if a is None or n is None: m+=f" ours {'none: '+' '.join(sa.split())[-200:] if a is None else 'whole'}, ngspice {'none: '+' '.join(sn.split())[-160:] if n is None else 'whole'}"
        elif len(a)!=len(n): m+=f" POINTS {len(a)}/{len(n)}"
        else:
            for w,i in (("onoise",1),("inoise",2)):
                e=max((abs(p[i]-q[i])/(q[i] or 1),p[0],p[i],q[i]) for p,q in zip(a,n))
                if e[0]>1e-4: m+=f" {w} {e[0]:.2g} at {e[1]:.3g} Hz ({e[2]:.6g} for {e[3]:.6g})"
            if ta and tn:
                for w,i in (("ototal",0),):
                    e=abs(ta[i]-tn[i])/(tn[i] or 1)
                    if e>1e-4: m+=f" {w} {e:.2g} ({ta[i]:.6g} for {tn[i]:.6g})"
            else: m+=f" NO TOTAL ours {ta} ngspice {tn}"
        out.append((temp,m,x,[l for l in sa.split("\n") if "warning" in l or "refused" in l]))
    return seed,out
def hand():
    """4 k T R at the input at every frequency, and at the output below 1 / (1 + (w R C)^2) of it."""
    import math
    for c,farads,t in (("1n",1e-9,27),("1n",1e-9,100),("100p",1e-10,-40)):
        text=f"rc\nvin in 0 dc 0 ac 1\nr1 in out 1k\nc1 out 0 {c}\n.temp {t}\n.noise v(out) vin dec 1000 1 1g\n.end\n"
        with tempfile.TemporaryDirectory(dir="/dev/shm") as d: a,n=go("o",text,d,"a")[1],go("n",text,d,"n")[1]
        kT,w=1.380649e-23*(t+273.15),2*math.pi*1e3*farads; out,at=math.sqrt(4e3*kT/w*(math.atan(1e9*w)-math.atan(w))),math.sqrt(4e3*kT*(1e9-1))
        print(f"{c} at {t}: by hand {out:.7g} and {at:.7g}; ours {a[0]/out-1:+.1e} and {a[1]/at-1:+.1e} off, ngspice {n[0]/out-1:+.1e} and {n[1]/at-1:+.1e}")
if __name__=="__main__":
    if sys.argv[1]=="hand": sys.exit(hand())
    a,n=int(sys.argv[1]),int(sys.argv[2]); held=total=0
    with ThreadPoolExecutor(10) as p:
        for s,out in p.map(one,range(a,a+n)):
            for t,m,x,w in out:
                total+=1; held+=not m
                if m: print(f"{s} at {t}:{m}",flush=True); open(f"{KEEP}/noise{s}_{t}.cir","w").write(x)
            if s<a+3:
                for l in out[0][3][:3]: print("   said:",l[-170:])
    print(f"{held} of {total} held")
