"""An RC behind two sources of random corners against its exact solution, segment by segment. corners.py seed count; the programs as in circuits.py"""
import random,sys,tempfile
from math import exp,expm1
from circuits import run,KEEP
from concurrent.futures import ProcessPoolExecutor
def make(r,T):
    g=[k*T/10 for k in range(11)]; jit=lambda t:t*(1+r.choice([0,0,0,2.3e-16,1e-15,1e-13,1e-11,1e-9,1e-6,-1e-13,-1e-9]))
    if r.random()<.5:
        lo,hi=round(r.uniform(-2,2),2),round(r.uniform(-2,2),2); td=jit(r.choice(g[:6])); tr,tf=(T*r.choice([1e-9,1e-7,1e-5,1e-3,.1]) for _ in "ab"); pw=jit(r.choice(g[1:4]))*r.choice([1,1,1e-4,1e-6]); per=(tr+pw+tf)*r.choice([1.0000001,1.5,3,20]); per=max(per,T/60)
        # exact corners, a period after the other
        P=[(0.,lo)]; t=td
        while t<=T*1.0001 and len(P)<4000: P+=[(t,lo),(t+tr,hi),(t+tr+pw,hi),(t+tr+pw+tf,lo)]; t+=per
        return f"pulse({lo} {hi} {td!r} {tr!r} {tf!r} {pw!r} {per!r})",P
    t=sorted({jit(r.choice(g)) for _ in range(r.randint(2,8))}|{0.}); P=[(x,round(r.uniform(-2,2),2)) for x in t]; return "pwl("+" ".join(f"{a!r} {b}" for a,b in P)+")",P
KEYS={}
def at(P,t):
    import bisect; K=KEYS.get(id(P)) or KEYS.setdefault(id(P),[p[0] for p in P]); k=bisect.bisect_right(K,t)-1
    if k>=len(P)-1: return P[-1][1]
    (a,x),(b,y)=P[k],P[k+1]; return x if b<=a else x+(y-x)*(t-a)/(b-a)
def exact(Ps,W,tau,ts):
    """v'=(u-v)/tau, u a weighted sum of broken lines; at the times ts."""
    cuts=sorted({p[0] for P in Ps for p in P if p[0]<=max(ts)}|set(ts)|{0.}); u=lambda t:sum(w*at(P,t) for P,w in zip(Ps,W)); v=u(0.); out={0.:v}
    for a,b in zip(cuts,cuts[1:]):
        h=b-a; ua=u(a); 
        mid=u(a+h/2); s=(mid-ua)/(h/2) if h>0 else 0; e=-expm1(-h/tau); v=v+(ua-v)*e+s*(h-tau*e); out[b]=v
    return [out[t] for t in ts]
def one(seed):
    KEYS.clear()
    r=random.Random(seed); T=r.choice([1e-9,1e-6,1e-3,1.,1e3]); (s1,P1),(s2,P2)=make(r,T),make(r,T); r1,r2=1e3,r.choice([1e3,5e3]); tau=T*r.choice([1e-3,1e-2,.1]); R=r1*r2/(r1+r2); c=tau/R; stop=r.choice([T,T/2,T/2*(1+1e-12),T*.7,T/5]); n=r.choice([20,50,200,1000])
    big=r.choice(["","",f" 0 {T/r.choice([10,50,1000])!r}"]); t=f"t\nv1 a 0 {s1}\nv2 d 0 {s2}\nr1 a b 1k\nr2 d b {r2!r}\nc1 b 0 {c!r}\n.tran {stop/n!r} {stop!r}{big}\n.end\n"
    with tempfile.TemporaryDirectory(dir="/dev/shm") as d: A,sa,ba=run("o",t,d,"a"); N,_,_=run("n",t,d,"n")
    def err(P):
        if P is None: return 9.,0,0
        ts=[x[0] for x in P[2]]; i=P[1].index("v(b)"); e=exact((P1,P2),(R/r1,R/r2),tau,ts); return max((abs(x[i]-y),x[0],len(ts)) for x,y in zip(P[2],e))
    a,n_=err(A),err(N); ends=A is not None and abs(A[2][-1][0]-stop)<=1e-9*stop; return seed,a,n_,ends,t,sa
if __name__=="__main__":
    a,n=int(sys.argv[1]),int(sys.argv[2]); bad=0; import statistics; ea,en=[],[]
    with ProcessPoolExecutor(8) as x:
        for s,A,N,ends,t,sa in x.map(one,range(a,a+n),chunksize=4):
            ea.append(A[0]); en.append(N[0])
            if not ends or A[0]>max(.03,3*N[0]): bad+=1; open(f"{KEEP}/corner{s}.cir","w").write(t); print(f"{s}: ours {A[0]:.3g} at {A[1]:.6g} ({A[2]} points), ngspice {N[0]:.3g} at {N[1]:.6g} ({N[2]})","" if ends else "ENDS EARLY "+" ".join(sa.split())[-100:],flush=True)
    print(f"{a}..{a+n-1}: {bad} worse than ngspice; error, median and worst: ours {statistics.median(ea):.2g} {max(ea):.2g}, ngspice {statistics.median(en):.2g} {max(en):.2g}")
