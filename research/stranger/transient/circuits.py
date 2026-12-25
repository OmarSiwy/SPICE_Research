"""Random circuits, as typed and fine, by ours (1 and 16 threads, the same bytes?) and ngspice 47.
circuits.py seed count linear|device|new|all; OURS and NG name the programs, LIMIT the seconds a run may take, KEEP the folder for the decks that did not hold."""
import random,sys,os,subprocess,tempfile,re
from concurrent.futures import ThreadPoolExecutor
import numpy as np
sys.path.insert(0,os.path.join(os.path.dirname(os.path.abspath(__file__)),"../analyses")); import compare as C
OURS=os.environ["OURS"]; NG=os.environ.get("NG","ngspice"); KEEP=os.environ.get("KEEP",".")
def source(r,T,amp):
    lo,hi=r.uniform(-amp,amp),r.uniform(-amp,amp); f=lambda x:f"{x:.4g}"; k=r.choice("pulse pulse pulse sin exp pwl".split())
    if k=="pulse":
        tr,tf=(r.choice([T/1e5,T/1e3,T/50,T/10]) for _ in "ab"); w=r.uniform(.02,.4)*T; return f"pulse({f(lo)} {f(hi)} {f(r.choice([0,r.uniform(0,.4)*T]))} {f(tr)} {f(tf)} {f(w)} {f((w+tr+tf)*r.uniform(1.05,3))})"
    if k=="sin": return f"sin({f(lo)} {f(hi)} {f(r.uniform(.5,12)/T)} {f(r.choice([0,r.uniform(0,.3)*T]))} {f(r.choice([0,0,3/T]))} {f(r.choice([0,0,r.uniform(0,360)]))})"
    if k=="exp": a=r.uniform(0,.3)*T; return f"exp({f(lo)} {f(hi)} {f(a)} {f(r.uniform(.005,.2)*T)} {f(a+r.uniform(.1,.5)*T)} {f(r.uniform(.005,.2)*T)})"
    t=sorted(r.uniform(0,1)*T for _ in range(r.randint(1,8))); return "pwl(0 "+f(lo)+" "+" ".join(f"{f(x)} {f(r.uniform(-amp,amp))}" for x in t)+")"
MOD={"d":".model d1 d is=1e-14 cjo=1p tt=1n vj=0.8 m=0.4 rs=3 bv=30","qn":".model qn npn bf=100 is=1e-15 cje=1p cjc=0.5p tf=0.1n tr=3n rb=80 rc=8 re=1 vaf=60 ikf=20m","qp":".model qp pnp bf=60 is=1e-15 cje=1p cjc=0.7p cjs=0.6p tf=0.4n tr=8n rb=60 vaf=40",
 "n1":".model n1 nmos level=1 vto=0.7 kp=100u lambda=0.02 gamma=0.4 cgso=0.3n cgdo=0.3n tox=10n cj=0.5m cjsw=0.3n","p1":".model p1 pmos level=1 vto=-0.7 kp=40u lambda=0.02 gamma=0.4 cgso=0.3n cgdo=0.3n tox=10n cj=0.5m",
 "n3":".model n3 nmos level=3 vto=0.7 kp=100u theta=0.1 eta=0.05 vmax=1e5 nsub=1e16 tox=20n cgso=0.3n cgdo=0.3n nfs=1e11","n8":".model n8 nmos level=8 version=3.3.0 vth0=0.5 tox=5n u0=400","n14":".model n14 nmos level=54 version=4.8.2 toxe=2n vth0=0.4 u0=0.04",
 "jn":".model jn njf vto=-2 beta=1m lambda=0.01 cgs=2p cgd=1p rd=10 rs=10","sw":".model sw sw vt=0.3 vh=0.2 ron=20 roff=10meg","vd":".model vd vdmos nchan vto=2 kp=0.5 rd=0.2 rs=0.1 rg=3 cgdmax=20p cgdmin=2p cgs=20p cjo=20p is=1e-13"}
def deck(seed,kind):
    r=random.Random(seed); T=10**r.uniform(-8.3,-6.5); f=lambda x:f"{x:.4g}"; amp=r.choice([1,3,3,5]); N=["n%d"%i for i in range(1,r.randint(3,7))]; L=[]; used=set(); node=lambda:r.choice(N)
    def two():
        a=node(); b=r.choice([x for x in N+["0"] if x!=a]); return a,b
    L.append(f"v1 s1 0 {source(r,T,amp)}"); L.append(f"rs1 s1 {N[0]} {f(10**r.uniform(1.5,3.5))}")
    if r.random()<.5: L.append(f"v2 s2 0 {source(r,T,amp)}"); L.append(f"rs2 s2 {N[-1]} {f(10**r.uniform(1.5,3.5))}")
    for i,n in enumerate(N): # each node a way to ground and to its neighbour, and most a capacitance
        L.append(f"rg{i} {n} 0 {f(10**r.uniform(3,5))}")
        if i: L.append(f"rn{i} {N[i-1]} {n} {f(10**r.uniform(2,4))}")
        if r.random()<.8: L.append(f"cg{i} {n} 0 {f(T*10**r.uniform(-6.5,-3.5))}")
    for j in range(r.randint(1,5)):
        k=r.choice({"linear":"r c c l l k e g f".split(),"device":"d d qn qp n1 p1 n3 jn c l".split(),"new":"n8 n14 vd sw d n1 qn c l b".split(),"all":"r c l k e g d d qn qp n1 p1 n3 jn n8 n14 vd sw sw b b".split()}[kind]); a,b=two(); c=node()
        if k=="r": L.append(f"r{j} {a} {b} {f(10**r.uniform(2,5))}")
        if k=="c": L.append(f"c{j} {a} {b} {f(T*10**r.uniform(-6.5,-3.5))}")
        if k=="l": L.append(f"l{j} {a} m{j} {f(T*10**r.uniform(.5,3))}"); L.append(f"rl{j} m{j} {b} {f(10**r.uniform(1,3))}")
        if k=="k": x,y=T*10**r.uniform(.5,3),T*10**r.uniform(.5,3); L+= [f"la{j} {a} ma{j} {f(x)}",f"ra{j} ma{j} {b} {f(10**r.uniform(1,3))}",f"lb{j} {c} mb{j} {f(y)}",f"rb{j} mb{j} 0 {f(10**r.uniform(1,3))}",f"k{j} la{j} lb{j} {r.choice([.3,.9,.999,1,-.8])}"]
        if k=="e": L.append(f"e{j} o{j} 0 {a} {b} {f(r.uniform(-1,1))}"); L.append(f"ro{j} o{j} {c} {f(10**r.uniform(2,4))}")
        if k=="g": L.append(f"g{j} {c} 0 {a} {b} {f(r.uniform(-1e-4,1e-4))}")
        if k=="f": L.append(f"f{j} {c} 0 v1 {f(r.uniform(-.5,.5))}")
        if k=="b": L.append(f"b{j} {c} 0 "+r.choice([f"i=1m*tanh(v({a}))",f"i=v({a})*v({b if b!='0' else a})*1e-5",f"i=1u*(exp(min(v({a}),1)*5)-1)",f"i=v({a})>0.5?1u*v({a}):0"]))
        if k=="d": used.add(k); L.append(f"d{j} {a} {b} d1"+r.choice([""," 3"]).replace(" 3"," area=3"))
        if k in("qn","qp"): used.add(k); L.append(f"q{j} {a} {c} {b} {k}")
        if k in("n1","p1","n3","n8","n14"): used.add(k); l={"n14":"0.1u","n8":"0.25u"}.get(k,"0.5u"); L.append(f"m{j} {a} {c} {b} 0 {k} w={r.choice([1,5,20])}u l={l} ad=2p as=2p pd=6u ps=6u" if k!="p1" else f"m{j} {a} {c} {b} s1 {k} w={r.choice([1,5,20])}u l={l} ad=2p as=2p pd=6u ps=6u")
        if k=="jn": used.add(k); L.append(f"j{j} {a} {c} {b} jn")
        if k=="vd": used.add(k); L.append(f"m{j} {a} {c} {b} vd")
        if k=="sw": used.add(k); L.append(f"s{j} {a} {b} {c} 0 sw")
    L+= [MOD[u] for u in sorted(used)]; opt=[]
    if r.random()<.15: opt.append("method=gear")
    if r.random()<.1: opt.append("reltol="+r.choice(["1e-4","1e-5","5e-3"]))
    if r.random()<.05: opt.append("trtol=1")
    tail="" if r.random()<.75 else f" {f(r.uniform(.1,.7)*T)}"; uic=r.random()<.15
    if uic and r.random()<.6: L.append(f".ic v({node()})={f(r.uniform(-2,2))}")
    return L,opt,(f"{f(T/r.choice([50,100,200]))} {f(T)}",tail,uic,T)
def run(tool,text,d,tag,th=1):
    p=f"{d}/{tag}.cir"; o=f"{d}/{tag}.raw"; open(p,"w").write(text); cmd=[OURS,p,"out="+o,"format=raw",f"threads={th}"] if tool=="o" else [NG,"-b","-r",o,p]
    try: q=subprocess.run(cmd,capture_output=True,text=True,timeout=float(os.environ.get("LIMIT","100")),cwd=d)
    except subprocess.TimeoutExpired: return None,"TIMEOUT",b""
    P=[x for x in C.raw(o) if x[1][0]=="time"] if os.path.exists(o) else []; P=[x for x in P if x[2]]; return (P[0] if P else None),q.stdout+q.stderr,(open(o,"rb").read() if os.path.exists(o) else b"")
def worst(A,F):
    """A's nodes at its own points against F between its points: as a share of F's swing."""
    ta,tf=np.array([x[0] for x in A[2]]),np.array([x[0] for x in F[2]]); a,f=np.array(A[2]),np.array(F[2]); w=(0,"",0)
    for n in A[1][1:]:
        if n in F[1] and n.startswith("v("):
            y=f[:,F[1].index(n)]; s=max(np.ptp(y),1e-3); e=np.where(ta<tf[0],0,np.abs(a[:,A[1].index(n)]-np.interp(ta,tf,y))); k=e.argmax(); w=max(w,(e[k]/s,n,ta[k]))
    return w
def one(seed,kind):
    L,opt,(tr,tail,uic,T)=deck(seed,kind); u=" uic" if uic else ""; O=[".options "+" ".join(opt)] if opt else []; end=["",".end",""]
    typed="\n".join(["t",*L,*O,f".tran {tr}{tail}{u}",*end]); fine="\n".join(["t",*L,".options reltol=1e-6 vntol=1e-9 abstol=1e-15",f".tran {tr}{tail or ' 0'} {T/4000:.4g}{u}",*end])
    with tempfile.TemporaryDirectory(dir="/dev/shm") as d:
        A,sa,ba=run("o",typed,d,"a"); _,_,bb=run("o",typed,d,"a",16); N,sn,_=run("n",typed,d,"n"); FA,s1,_=run("o",fine,d,"fa"); FN,s2,_=run("n",fine,d,"fn")
    msg=[]; stop=float(tr.split()[1]); full=lambda P:P is not None and P[2][-1][0]>stop*(1-1e-6)
    if ba!=bb: msg.append("BYTES")
    if not full(A): msg.append("OURS ENDS "+(f"{A[2][-1][0]/stop:.3f}" if A else "none")+" "+" ".join(sa.split())[-160:]+(" (ngspice whole)" if full(N) else " (ngspice not either)"))
    if not full(FA): msg.append("our FINE ends "+(f"{FA[2][-1][0]/stop:.3f}" if FA else "none")+(" (ngspice's whole)" if full(FN) else ""))
    if full(FA) and full(FN):
        p=worst(FA,FN)
        if p[0]>3e-3: msg.append(f"FINE PART {p[0]:.2g} at {p[1]} {p[2]:.4g}")
        if full(A) and full(N):
            x,y=worst(A,FA),worst(N,FN)
            if x[0]>.01 and x[0]>3*y[0]: msg.append(f"INEXACT ours {x[0]:.2g} at {x[1]} {x[2]:.4g}, ngspice {y[0]:.2g} ({len(A[2])}/{len(N[2])} points)")
            if y[0]>.01 and y[0]>3*x[0]: msg.append(f"ngspice inexact {y[0]:.2g}, ours {x[0]:.2g}")
            if len(A[2])>2*len(N[2]): msg.append(f"POINTS {len(A[2])}/{len(N[2])}")
    warn=[l for l in sa.split("\n") if "warning" in l]
    return seed,msg,warn,typed
if __name__=="__main__":
    a,n,kind=int(sys.argv[1]),int(sys.argv[2]),sys.argv[3]; held=0
    with ThreadPoolExecutor(8) as x:
        for s,m,w,t in x.map(lambda s:one(s,kind),range(a,a+n)):
            if m: print(f"{kind} {s}: "+"; ".join(m)[:420],flush=True); open(f"{KEEP}/{kind}{s}.cir","w").write(t)
            else: held+=1
    print(f"{kind} {a}..{a+n-1}: {held} of {n} held")
