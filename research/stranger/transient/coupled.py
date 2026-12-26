"""Transients with |k| from 0.9 to 1 and fast edges, pairs and groups of three, by two programs with one thread each and, where they part, by ngspice 47.
coupled.py old new first count; NG, KEEP. Every deck the old one runs the new one must run; one that parts is a ring, for parts.py. TIGHT=1: |k| up to 0.995, reltol 1e-6 and abstol 1e-14."""
import os,random,subprocess,sys,tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
os.environ.setdefault("OURS","x"); sys.path.insert(0,os.path.dirname(os.path.abspath(__file__))); import circuits as K
KEEP=os.environ.get("KEEP","."); TIGHT=os.environ.get("TIGHT")
def deck(seed):
    r=random.Random(seed); f=lambda x:f"{x:.4g}"; kind="under" if TIGHT else ("under","near","one")[seed%3]; count=3 if r.random()<.4 else 2; series=r.random()<.5; diode=r.random()<.4; e=10**r.uniform(-12,-9); T=max(400*e,10**r.uniform(-8.5,-6)); l=10**r.uniform(-9,-3); sign=lambda:r.choice([1,1,-1])
    def k(): return {"under":lambda:r.uniform(.9,.995 if TIGHT else .9995),"near":lambda:1-10**r.uniform(-12,-3.3),"one":lambda:1.}[kind]()
    w=r.uniform(.1,.4)*T; d=r.choice([0,r.uniform(.02,.2)*T]); Z=10**r.uniform(1,3.5); C=lambda:f(10**r.uniform(-13,-9.5)); L=[f"v1 s 0 pulse(0 {r.choice([1,5])} {f(d)} {f(e)} {f(e)} {f(w)} {f(2.5*w+2*e)})",f"rs s a {f(Z)}"]; ls=[l*r.choice([1,1,4,.25,.01]) for _ in range(count)]
    # Couplings of a group that is possible: two as drawn, the third their product and a share of what is left (at k = 1 nothing is).
    if series:
        n=["a","b","c"]; L.append(f"l1 0 a {f(ls[0])}"); L+= [f"l{i+1} {n[i-1]} {n[i]} {f(ls[i])}" for i in range(1,count)]; far=n[count-1]
        if r.random()<.7: L.append(f"ca a 0 {C()}")
    else:
        n=["a","b","c"]; L+= [f"l{i+1} {n[i]} 0 {f(ls[i])}" for i in range(count)]; far=n[count-1]; L+= [f"rb{i} {n[i]} 0 {f(Z*10**r.uniform(-.5,2))}" for i in range(1,count)]
    L.append(f"cf {far} 0 {C()}")
    if diode: L+= [f"d1 {far} o dd",f"ro o 0 {f(Z*10**r.uniform(0,1.5))}",f"co o 0 {C()}",".model dd d is=1e-14 rs=1 cjo=1p"]
    a=sign()*k(); L.append(f"k1 l1 l2 {a!r}")
    if count==3: b=sign()*k(); c=a*b+r.choice([-.9,0,.5,1.])*(((1-a*a)*(1-b*b))**.5)*(1-1e-9); L+= [f"k2 l2 l3 {b!r}",f"k3 l1 l3 {c!r}"]
    return "\n".join(["hard",*L,*([".options reltol=1e-6 abstol=1e-14"] if TIGHT else []),f".tran {f(T/r.choice([50,200]))} {f(T)}",".end",""]),[kind,"three" if count==3 else "pair","series" if series else "apart","diode" if diode else "linear"]
def go(p,t,d,tag):
    f,o=f"{d}/{tag}.cir",f"{d}/{tag}.raw"; open(f,"w").write(t); ng="ngspice" in p; q=None
    try: q=subprocess.run([p,"-b","-r",o,f] if ng else [p,f,"out="+o,"format=raw","threads=1"],capture_output=True,text=True,timeout=120)
    except subprocess.TimeoutExpired: return None,"TIMEOUT"
    P=[x for x in K.C.raw(o) if x[1][0]=="time" and x[2]] if os.path.exists(o) else []; end=float(t.split(".tran ")[1].split()[1]); return (P[0] if P and P[0][2][-1][0]>end*(1-1e-6) else None),q.stdout+q.stderr
def one(s):
    t,tag=deck(s); r=""
    with tempfile.TemporaryDirectory(dir="/dev/shm") as d:
        a,sa=go(sys.argv[1],t,d,"o"); b,sb=go(sys.argv[2],t,d,"n")
        if (a is None)!=(b is None) or a is None: n,_=go(os.environ["NG"],t,d,"g"); r=" ngspice "+("ends" if n else "fails")
    if a is None and b is None: return s,tag,("both refuse" if "refused" in sa and "refused" in sb else "both fail"),r,t
    if b is None: return s,tag,"OLD ALONE",r+" "+" ".join(sb.split())[-90:],t
    if a is None: return s,tag,"new alone",r+" "+" ".join(sa.split())[-90:],t
    w=max(K.worst(a,b)[0],K.worst(b,a)[0]); same=len(a[2])==len(b[2])
    return s,tag,"same points" if same and w<1e-3 else "PARTS",f"{len(a[2])}/{len(b[2])} points, {w:.2g} of the swing",t
if __name__=="__main__":
    a,n=int(sys.argv[3]),int(sys.argv[4]); c=Counter(); far=[]
    with ThreadPoolExecutor(8) as x:
        for s,tag,what,more,t in x.map(one,range(a,a+n)):
            c[tag[0],what]+=1; c["all",what]+=1
            if what!="same points": print(s,*tag,what,more,flush=True); open(f"{KEEP}/hard{s}.cir","w").write(t)
            else: far.append(float(more.split(", ")[1].split()[0]))
    for k in sorted(c): print(*k,c[k])
    if far: print(f"furthest apart at the same points {max(far):.2g} of the swing, median {sorted(far)[len(far)//2]:.2g}")
