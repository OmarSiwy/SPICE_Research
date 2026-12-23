"""Count, per Newton iteration, the factor columns and pairs a partial refactor must redo when only the
devices evaluated in that iteration (TL_MASK log) changed their stamps. A change of the step weight redoes all."""
import sys,re,numpy as np,collections
E="/home/claude/work/r5/timeloop/exp/"
def deck(c):
    fixed={"0"}; edges=set(); order=[]; seen=set()
    def nd(x):
        if x not in seen: seen.add(x); order.append(x)
    names=[]
    for l in open(E+"decks/"+c+".cir"):
        f=l.split()
        if not f or f[0][0] in "*." : 
            if f and f[0]==".control": break
            continue
        k=f[0][0]
        if k=="v":
            nd(f[1]);nd(f[2]); fixed.add(f[1])
        elif k in "rc": nd(f[1]);nd(f[2]); edges.add((f[1],f[2]))
        elif k=="m": [nd(x) for x in f[1:5]]; [edges.add((f[1+i],f[1+j])) for i in range(4) for j in range(i)]
    # ngspice numbers nodes by first use, ground 0
    num={n:i+1 for i,n in enumerate([x for x in order if x!="0"])}; num["0"]=0
    return num,fixed,edges
def mmd(adj,first=frozenset(),floor=0):
    n=len(adj); perm=[]; alive=set(adj); parent={}; cnt={}; struct={}
    pos={}
    while alive:
        pool=[v for v in alive if v in first] or alive
        md=max(floor,min(len(adj[v]) for v in pool))
        blocked=set(); batch=[]
        for v in sorted(pool):
            if len(adj[v])<=md and v not in blocked:
                batch.append(v); blocked.update(adj[v]); blocked.add(v)
        for v in batch:
            nb=set(adj[v]); struct[v]=nb; cnt[v]=len(nb); pos[v]=len(perm); perm.append(v); alive.discard(v)
            for a in nb: adj[a].discard(v); adj[a].update(nb-{a})
            adj[v]=set()
    for v in perm: parent[v]=min(struct[v],key=lambda a:pos[a]) if struct[v] else None
    return perm,pos,parent,cnt
def main(c,maskfile,mode):
    num,fixed,edges=deck(c); fx={num[f] for f in fixed}
    adj={i:set() for i in num.values() if i not in fx}
    for a,b in edges:
        a,b=num[a],num[b]
        if a!=b and a not in fx and b not in fx: adj[a].add(b);adj[b].add(a)
    dev=set()
    for l in open(E+"decks/"+c+".cir"):
        if l[0]=="m": dev.update(num[x] for x in l.split()[1:5])
    lin=frozenset(v for v in adj if v not in dev)
    perm,pos,parent,cnt=mmd(adj,lin if mode=="lin" else frozenset(),2 if mode!="mmd" else 0);
    d={}
    for v in reversed(perm): d[v]=1+(d[parent[v]] if parent[v] is not None else 0)
    print("  ordering",mode,"depth",max(d.values()),"linear-only",len(lin),"device",len(adj)-len(lin),end="  ")
    pairs={v:cnt[v]*(cnt[v]+1) for v in perm}; tot=sum(pairs.values()); n=len(perm)
    r=np.fromfile(maskfile,dtype=np.int32).reshape(-1,5)
    heads=np.flatnonzero(r[:,0]==-1); ends=np.append(heads[1:],len(r))
    S=collections.Counter(); depth=0; lastw=None
    for h,e in zip(heads,ends):
        if r[h,1]!=1: continue
        dt,order=r[h,4],r[h,3]; w=(order,int(dt)); S["iters"]+=1; S["evals"]+=e-h-1
        if w!=lastw: S["full"]+=1; S["cols"]+=n; S["pairs"]+=tot; lastw=w; continue
        t=set()
        for d in r[h+1:e]:
            q=[int(x) for x in set(d[:4].tolist()) if x not in fx]
            for x in q:
                while x is not None and x not in t: t.add(x); x=parent[x]
        S["part"]+=1; S["pcols"]+=len(t); S["ppairs"]+=sum(pairs[v] for v in t); S["cols"]+=len(t); S["pairs"]+=sum(pairs[v] for v in t); S["none"]+=(len(t)==0)
    p=max(1,S["part"])
    print(f"{c}: n={n} pairs={tot} iters={S['iters']} weight changes={S['full']} evals/iter={S['evals']/S['iters']:.1f} | partial iteration: cols {S['pcols']/p:.1f} ({S['pcols']/p/n:.1%}), pairs {S['ppairs']/p/max(tot,1):.1%}, none {S['none']} | whole run: cols {S['cols']/S['iters']/n:.1%}")
for m in ('mmd','deg2','lin'): main(sys.argv[1],sys.argv[2],m)
