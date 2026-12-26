"""Random transients with coupled coils, as typed and fine, by ours (1 and 16 threads) and ngspice 47.
coils.py seed count; OURS, NG, KEEP."""
import os,random,sys,tempfile
from concurrent.futures import ThreadPoolExecutor
import numpy as np
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__))); import circuits as K
KEEP=os.environ.get("KEEP",".")
def deck(seed):
    r=random.Random(seed); T=10**r.uniform(-8,-4); f=lambda x:f"{x:.4g}"; amp=r.choice([1,3,5]); L=[f"v1 s1 0 {K.source(r,T,amp)}",f"rs1 s1 a0 {f(10**r.uniform(1,2.5))}"]; coils=[]; n=r.randint(2,6); Z=10**r.uniform(1.5,3); tag=[]
    if r.random()<.3: L.append(f"vcc vcc 0 {f(r.uniform(2,12))}"); tag.append("supply")
    if r.random()<.3: L+= [f"v2 s2 0 {K.source(r,T,amp)}",f"rs2 s2 a1 {f(10**r.uniform(1,2.5))}"]
    last="a0"; m_=[]
    for i in range(n):
        l=Z*T*10**r.uniform(-2.5,-.5); way=r.random(); a=f"a{i}"; mark=r.choice(["","","",f" m={r.choice([2,3])}"])
        if i and way<.25: ends=(last,f"b{i}"); L.append(f"rb{i} b{i} 0 {f(Z*10**r.uniform(-1,1))}"); last=f"b{i}"; tag.append("series")
        elif "supply" in tag and way<.45: ends=("vcc",a); last=a
        elif i and way<.6: ends=(a,last); last=a
        else: ends=(a,"0") if r.random()<.7 else ("0",a); last=a
        L.append(f"l{i} {ends[0]} {ends[1]} {f(l)}{mark}"); coils.append(l); m_.append(mark)
        if a in ends: L.append(f"ra{i} {a} 0 {f(Z*10**r.uniform(-.7,1.5))}")
        if r.random()<.7: L.append(f"c{i} {last} 0 {f(T/Z*10**r.uniform(-3,-.7))}")
        if r.random()<.2: L.append(f"d{i} {last} 0 dd"); tag.append("diode")
    # Couplings by the angles of unit vectors, so that a group is possible.
    V=np.array([[r.gauss(0,1) for _ in range(n)] for _ in range(n)]); V/=np.linalg.norm(V,axis=1)[:,None]; kind=r.choice(["pairs","all","ideal","tight","zero"]); k=0
    def put(i,j,x):
        nonlocal k; L.append(f"k{k} l{i} l{j} {x}"); k+=1
    if kind=="pairs":
        o=list(range(n)); r.shuffle(o)
        for i,j in zip(o[::2],o[1::2]): put(i,j,f(r.uniform(-1,1)))
    elif kind=="all":
        for i in range(n):
            for j in range(i): put(i,j,f"{.97*float(V[i]@V[j]):.4f}")
    elif kind=="ideal":
        s=[r.choice([1,1,-1]) for _ in range(n)]; g=r.randint(2,min(3,n))
        for i in range(g):
            for j in range(i): put(i,j,s[i]*s[j])
    elif kind=="tight": put(0,1,r.choice(["0.99","0.999","-0.99","0.9999"])); n>2 and put(1,2,"0.05")
    else: put(0,1,"0"); n>2 and put(1,2,f(r.uniform(-.9,.9)))
    tag.append(kind); uic=r.random()<.25
    if uic and r.random()<.6: L.append(f".ic v({r.choice(['a0',last])})={f(r.uniform(-1,1))}")
    if any(l.endswith("dd") for l in L): L.append(".model dd d is=1e-14 rs=1 cjo=1p")
    if any(m_): tag.append("m")
    return L,(f"{f(T/r.choice([50,100,200]))} {f(T)}"," uic" if uic else "",T),tag
def text(L,tr,u,T,fine): return "\n".join(["coils",*L,*([".options reltol=1e-6 vntol=1e-9 abstol=1e-15",f".tran {tr} 0 {T/4000:.4g}{u}"] if fine else [f".tran {tr}{u}"]),".end",""])
def one(seed):
    L,(tr,u,T),tag=deck(seed); typed,fine=text(L,tr,u,T,0),text(L,tr,u,T,1)
    with tempfile.TemporaryDirectory(dir="/dev/shm") as d:
        A,sa,ba=K.run("o",typed,d,"a"); _,_,bb=K.run("o",typed,d,"a",16); N,sn,_=K.run("n",typed,d,"n"); FA,s1,_=K.run("o",fine,d,"fa"); FN,s2,_=K.run("n",fine,d,"fn")
    msg=[]; stop=float(tr.split()[1]); full=lambda P:P is not None and P[2][-1][0]>stop*(1-1e-6)
    if ba!=bb: msg.append("BYTES")
    if not full(A): msg.append("OURS "+(f"ends {A[2][-1][0]/stop:.3f}" if A else "none")+" "+" ".join(sa.split())[-200:]+(" (ngspice whole)" if full(N) else " (ngspice not either: "+" ".join(sn.split())[-120:]+")"))
    elif not full(N): msg.append("ngspice alone fails: "+" ".join(sn.split())[-160:])
    if full(A) and not full(FA): msg.append("our FINE ends")
    if full(FA) and full(FN):
        p=K.worst(FA,FN)
        if p[0]>3e-3: msg.append(f"FINE PART {p[0]:.2g} at {p[1]} {p[2]:.4g}")
        if full(A) and full(N):
            x,y=K.worst(A,FA),K.worst(N,FN)
            if x[0]>.01 and x[0]>3*y[0]: msg.append(f"INEXACT ours {x[0]:.2g} at {x[1]} {x[2]:.4g}, ngspice {y[0]:.2g} ({len(A[2])}/{len(N[2])} points)")
            if len(A[2])>2*len(N[2]): msg.append(f"POINTS {len(A[2])}/{len(N[2])}")
    warn=[l[-150:] for l in sa.split("\n") if "warning" in l]
    return seed,msg,warn,typed,tag
if __name__=="__main__":
    a,n=int(sys.argv[1]),int(sys.argv[2]); held=0
    with ThreadPoolExecutor(10) as x:
        for s,m,w,t,tag in x.map(one,range(a,a+n)):
            if m: print(f"{s} {'+'.join(tag)}: "+"; ".join(m)[:460],flush=True); open(f"{KEEP}/coils{s}.cir","w").write(t)
            else: held+=1
    print(f"{held} of {n} held")
