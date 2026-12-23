import sys,collections
for c in sys.argv[1:]:
    rows=[];cur=None
    L=open(f"/home/claude/work/r5/timeloop/exp/out/{c}.it").read().split("\n")
    solves=collections.OrderedDict()
    for a,b in zip(L[0::2],L[1::2]):
        f=a.split(); r=int(b.split()[1]); solves.setdefault(int(f[0]),[]).append((int(f[1]),int(f[2]),int(f[3]),float(f[4]),float(f[5]),int(f[6]),float(f[7]),float(f[8]),r))
    st=[s for s in solves.values() if s[0][0]==1]
    if not st: st=[s for s in solves.values()][1:]
    k=collections.Counter(len(s) for s in st)
    hs=[s[0][4] for s in st]
    print(c,"solves",len(st),"iters",sum(len(s) for s in st),"k-hist",sorted(k.items()))
    print("   h at 10 ps:",sum(abs(h-1e-11)<1e-16 for h in hs),"distinct h",len(set("%.6g"%h for h in hs)))
    # speculation: last iterate's k
    d1=[s[0][6] for s in st]; d2=[s[1][6] for s in st if len(s)>1]
    q=lambda v,p: sorted(v)[int(p*(len(v)-1))]
    print("   |dx1|/tol pct 5,25,50,75,95:",["%.3g"%q(d1,p) for p in(.05,.25,.5,.75,.95)]," |dx2|/tol:",["%.3g"%q(d2,p) for p in(.05,.25,.5,.75,.95)])
    print("   first update already within tol:",sum(x<=1 for x in d1))
    v1=[s[0][7] for s in st]; print("   |dv1|max V:",["%.3g"%q(v1,p) for p in(.05,.25,.5,.75,.95)])
