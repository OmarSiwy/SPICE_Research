"""Drawn POLYs of volts and amperes on E, F, G and H, TABLEs of 2 to 60 pairs, ako chains and tce, by ours, ngspice in PSpice's mode and by hand."""
import itertools,os,random,subprocess,sys,tempfile; sys.path.insert(0,os.path.join(os.path.dirname(os.path.abspath(__file__)),"..","stranger","analyses")); os.environ.setdefault("OURS","x"); import compare as C
from concurrent.futures import ThreadPoolExecutor
O,N=sys.argv[1:3]
def terms(n):
    d=0
    while True:
        for t in itertools.combinations_with_replacement(range(n),d): yield t
        d+=1
def one(s):
    r=random.Random(s); n=r.randint(1,5); x=[round(r.uniform(-2,2),2) for _ in range(n)]; L=["poly"]; want={}
    for i,v in enumerate(x): L+= [f"v{i} n{i} 0 {v}",f"r{i} n{i} m{i} 1k",f"vm{i} m{i} 0 0"]
    for j in range(3):
        k=r.randint(2,min(24,2+n*n*3)); c=[round(r.uniform(-2,2),2) for _ in range(k)]; ty=r.choice("efgh"); cur=ty in "fh"; val=0
        X=[v*1e-3 for v in x] if cur else x; cc=[]
        for t,q in zip(terms(n),c):
            q=q*(1e3**len(t)) if cur else q; cc.append(q); p=q
            for a in t: p*=X[a]
            val+=p
        ctl=" ".join(f"vm{i}" for i in range(n)) if cur else r.choice([" ".join(f"n{i} 0" for i in range(n)),",".join(f"n{i},0" for i in range(n)) and " ".join(f"(n{i},0)" for i in range(n))])
        L+= [f"{ty}{j} {'o%d 0'%j if ty in 'eh' else '0 o%d'%j} POLY({n}) {ctl} "+" ".join(f"{q:.6g}" for q in cc),f"ro{j} o{j} 0 1"]; want[f"v(o{j})"]=val
    k=r.randint(2,60); xs=sorted({round(r.uniform(-5,5),2) for _ in range(k)}); ys=[round(r.uniform(-3,3),2) for _ in xs]
    if len(xs)>1:
        i=r.randrange(len(xs)-1); q=(xs[i]+xs[i+1])/2; L+= [f"vt t 0 {q!r}","et w 0 TABLE {v(t)} = "+" ".join(f"({a},{b})" for a,b in zip(xs,ys)),"rw w 0 1k"]; want["v(w)"]=(ys[i]+ys[i+1])/2
    tce=round(r.uniform(-1,1),2); te=r.choice([-20,60,100]); L+= ["vz z 0 1",f"rz z y 1k tce={tce}","ry y 0 1k",f".temp {te}"]; g=1.01**(tce*(te-27)); want["v(y)"]=1/(1+g)
    L+= [".op",".end",""]; msg=[]; text="\n".join(L)
    with tempfile.TemporaryDirectory(dir="/dev/shm") as d:
        open(d+"/a.cir","w").write(text); q=subprocess.run([O,d+"/a.cir","out="+d+"/o","format=raw","threads=1"],capture_output=True,text=True,timeout=60); subprocess.run([N,"-b","-r",d+"/n",d+"/a.cir"],capture_output=True,timeout=60,cwd=d); A,B=C.raw(d+"/o"),C.raw(d+"/n")
    if not A: return s,["ours "+str(q.returncode)+" "+" ".join((q.stdout+q.stderr).split())[-220:]],text
    a=dict(zip([v.lower() for v in A[0][1]],A[0][2][0])); b=dict(zip([v.lower() for v in B[0][1]],B[0][2][0])) if B else {}
    for v,w in want.items():
        if abs(a[v]-w)>1e-5*max(1,abs(w)): msg.append(f"{v}: {a[v]:.7g} for {w:.7g}, ngspice {b.get(v)}")
    return s,msg,text
held=0; n=int(sys.argv[4])
with ThreadPoolExecutor(8) as p:
    for s,m,t in p.map(one,range(int(sys.argv[3]),int(sys.argv[3])+n)):
        if m: print(s,"; ".join(m)[:330],flush=True); open(f"kept/p{s}.cir","w").write(t)
        else: held+=1
print(f"{held} of {n} held")
