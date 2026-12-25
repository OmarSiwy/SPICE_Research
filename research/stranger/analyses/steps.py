# steps.py <ways> [analyses]: a run under .step, .temp or .nodeset against the same value typed into the deck, bit for bit, over twenty analyses; 1 and 16 threads
import sys,os,subprocess,re,concurrent.futures as cf; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__))); import compare as cmp
O=os.environ["OURS"]
base='''an amplifier with something of everything
.param x=1k
.model n nmos level=1 vto=0.5 kp=200u lambda=0.1 cgso=1n cgdo=1n
.model d d is=1e-14 cjo=1p
vdd vdd 0 1.8
vin g 0 dc 0.8 ac 1 sin(0.8 0.1 1meg)
rs g gg {x} tc1=1m
rd vdd out 10k
m1 out gg 0 0 n w=10u l=1u
cl out 0 1p
d1 out e d
re e 0 100k
'''
spbase=base.replace("vin g 0 dc 0.8 ac 1 sin(0.8 0.1 1meg)","vin g 0 dc 0.8 ac 1 portnum 1 z0 50").replace("vdd vdd 0 1.8","vdd vdd 0 1.8\nvo out 0 dc 1 portnum 2 z0 50")
an={"op":".op","dc":".dc vin 0 1 0.25","dctemp":".dc temp 0 100 50","dcres":".dc rd 5k 15k 5k","ac":".ac dec 3 1k 1g","noise":".noise v(out) vin dec 3 1k 1g","tf":".tf v(out) vin","sens":".sens v(out)","pz":".pz g 0 out 0 vol pz","sp":".sp dec 2 1meg 1g","tran":".tran 10n 3u","four":".tran 10n 3u\n.four 1meg v(out)","fft":".tran 10n 3u\n.fft v(out) np=256","trnoise":".tran 10n 1u\n.trannoise v(out) points=3","pss":".pss 1meg 64","hb":".hb 1meg 5","hbac":".hb 1meg 5\n.hbac dec 1 1k 10k","hbnoise":".hb 1meg 5\n.hbnoise v(out) vin dec 1 1k 10k","pac":".pac 1meg dec 1 1k 10k 2","pnoise":".pnoise v(out) vin dec 1 1k 10k 1meg"}
def run(t,threads=1):
    f=f"/dev/shm/st{os.getpid()}.{abs(hash(t))}.{threads}"; open(f+".cir","w").write(t); q=subprocess.run([O,f+".cir","out="+f+".raw","format=raw",f"threads={threads}"],capture_output=True,text=True,timeout=120); P=cmp.raw(f+".raw"); b=open(f+".raw","rb").read() if os.path.exists(f+".raw") else b""
    for e in (".cir",".raw"): os.path.exists(f+e) and os.remove(f+e)
    return q.returncode,P,(q.stdout+q.stderr).replace(f,""),b
def far(p,q):
    if len(p[2])!=len(q[2]) or [n for n in p[1]]!=[n for n in q[1]]: return f"shape {len(p[2])}x{len(p[1])} for {len(q[2])}x{len(q[1])}"
    worst=0;w=""
    for c,n in enumerate(p[1]):
        big=max([abs(r[c]) for r in q[2] if abs(r[c])==abs(r[c])] or [0]); d=max([0 if r[c]==s[c] or (r[c]!=r[c] and s[c]!=s[c]) else abs(r[c]-s[c]) for r,s in zip(p[2],q[2])] or [0])
        if d>worst*(big or 1) and d>1e-300: worst=d/(big or 1e-300); w=n
    return f"{w} by {worst:.1e}" if worst>0 else ""
def one(name,how):
    B=spbase if name=="sp" else base; a=an[name]
    if how=="param": st=".step param x list 1k 3k"; S=[B.replace("x=1k",f"x={v}") for v in ("1k","3k")]
    if how=="res": st=".step rd list 8k 12k"; S=[B.replace("rd vdd out 10k",f"rd vdd out {v}") for v in ("8k","12k")]
    if how=="src": st=".step vdd 1.6 2 0.4"; S=[B.replace("vdd vdd 0 1.8",f"vdd vdd 0 {v}") for v in ("1.6","2")]
    if how=="temp": st=".temp 0 85"; S=[B+f".temp {v}\n" for v in (0,85)]
    if how=="steptemp": st=".step temp list 0 85"; S=[B+f".temp {v}\n" for v in (0,85)]
    if how=="nodeset": st=".nodeset v(out)=1"; S=[B]
    if how=="tc": st=".step rs list 1k 3k"; S=[B.replace("{x}",v) for v in ("1k","3k")]
    c,P,t,b=run(B+st+"\n"+a+"\n.end\n"); c16,_,t16,b16=run(B+st+"\n"+a+"\n.end\n",16); out=[]
    if b!=b16 or t!=t16: out.append("1 and 16 threads differ")
    W=[]; codes=[]
    for s in S: q=run(s+a+"\n.end\n"); W+=q[1]; codes.append(q[0])
    msg=[l for l in t.split("\n") if "refused" in l or "NOT" in l or "failed" in l][:1]
    if c or any(codes): out.append(f"exit {c}, single {codes} {msg}")
    if len(P)!=len(W): out.append(f"{len(P)} plots {[p[0][:40] for p in P]} for {len(W)}")
    # order may be by analysis or by step
    if how=="nodeset": pairs=list(zip(P,W))
    else:
        h=len(W)//2; orders=[list(range(len(W))),[i//2+(i%2)*h for i in range(2*h)]]; best=min(orders,key=lambda o:sum(bool(far(p,W[i])) for p,i in zip(P,o))) if P and len(P)==len(W) else []; pairs=[(p,W[i]) for p,i in zip(P,best)]
    for p,q in pairs:
        f=far(p,q)
        if f and not (how=="nodeset" and "by" in f and float(f.split()[-1])<1e-3): out.append(f"{p[0][:44]}: {f}")
    return f"{name} {how}: "+("; ".join(out[:4]) if out else "same")
J=[(n,h) for h in sys.argv[1].split(",") for n in (sys.argv[2].split(",") if len(sys.argv)>2 else an)]
with cf.ThreadPoolExecutor(3) as e:
    R=list(e.map(lambda j:one(*j),J))
same=[r for r in R if r.endswith(": same")]; print(len(same),"same:"," ".join(sorted(r[:-6].replace(" ","/") for r in same))); print("\n".join(r[:420] for r in R if not r.endswith(": same")))
