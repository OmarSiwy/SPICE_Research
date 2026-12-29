"""How far a search's slopes are from right, with its points begun at their neighbour's operating point and from nothing.

    python3 search_slopes.py <circuit-spice of 42e73a36 with search_slopes.diff> <a deck of searches.py> <generations>

The patch has the program print each point and what was measured there (BR_SHOW), and switches the start off (BR_OFF). The oracle is the deck at each of those
points by itself, at tolerances a millionth as large. An error is a share of the measure's value, by a slope per e-fold of the size.
"""
import subprocess,re,sys,os,math,concurrent.futures
P,deck,gens=sys.argv[1],sys.argv[2],int(sys.argv[3])
def rows(off):
    e=dict(os.environ,BR_SHOW="1"); e.update({"BR_OFF":"1"} if off else {})
    out=subprocess.run([P,deck,"threads=1","out=/dev/shm/br-x"],capture_output=True,text=True,env=e).stderr
    r={}
    for l in out.split("\n"):
        if l.startswith("AT "):
            a,b=l[3:].split("|"); g,k,*x=a.split(); r[int(g),int(k)]=(list(map(float,x)),list(map(float,b.split())))
    return r
on,off=rows(False),rows(True)
text=open(deck).read(); names=re.findall(r"\.param (\w+)=opt1",text); n=len(names)
def exact(x):
    t=text
    for a,v in zip(names,x): t=re.sub(rf"\.param {a}=opt1\([^)]*\)",f".param {a}={v!r}",t)
    t=t.replace(" sweep optimize=opt1 results=gain,fu,pm,nin,isup model=how","").replace(".end\n",".option reltol=1e-9 vntol=1e-12 abstol=1e-18\n.mc 1\n.end\n")
    t=re.sub(r" goal [<>] \S+ weight=\S+","",t)
    f=f"/dev/shm/br-{abs(hash(tuple(x)))}"; open(f+".cir","w").write(t)
    subprocess.run([P,f+".cir","threads=1",f"out={f}.csv","format=csv"],capture_output=True,text=True)
    try:
        h,v=[l.split(",") for l in open(f+".csv").read().split("\n")[:2]]; d=dict(zip(h,map(float,v)))
        return [d.get(m,math.nan) for m in ("gain","fu","pm","nin","isup")]
    except Exception as e: return [math.nan]*5
    finally:
        for q in (".cir",".csv"):
            if os.path.exists(f+q): os.remove(f+q)
for name,r in (("start off",off),("start on",on)):
    keys=[k for k in r if 1<=k[0]<=gens]
    with concurrent.futures.ThreadPoolExecutor(12) as ex: truth=dict(zip(keys,ex.map(lambda k:exact(r[k][0]),keys)))
    err=[[] for _ in range(5)]; point=[[] for _ in range(5)]
    for g,k in keys:
        base=k-k%(n+1)
        for m in range(5):
            if k==base: point[m].append(abs(r[g,k][1][m]/truth[g,k][m]-1)); continue
            j=k%(n+1)-1; by=math.log(r[g,k][0][j]/r[g,base][0][j])
            s=(r[g,k][1][m]-r[g,base][1][m])/by; t=(truth[g,k][m]-truth[g,base][m])/by
            err[m].append(abs(s-t)/abs(truth[g,base][m]))
    q=lambda v,p:sorted(x for x in v if x==x)[int(p*(len([x for x in v if x==x])-1))] if any(x==x for x in v) else math.nan
    print(name,"slopes' error over the value, median / worst:"," ".join(f"{a} {q(err[m],.5):.1e}/{q(err[m],1):.1e}" for m,a in enumerate(("gain","fu","pm","nin","isup"))))
    print(name,"points' error, worst:"," ".join(f"{q(point[m],1):.1e}" for m in range(5)), "of", len(point[0]),"points,",len(err[0]),"slopes; no truth for",sum(x!=x for x in err[0]))
