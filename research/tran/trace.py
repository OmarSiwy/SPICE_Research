import subprocess,sys,re,os
prog=sys.argv[1]; tot=[]
print(f"{'circuit':22}{'trans':>7}{'steps':>7}{'it/st':>6} | awake by place, share of all evaluations: first between last | {'line stood':>10}{'curve':>7}{'in tol':>7} | {'far':>5}{'unmeas':>7}{'curved':>7} | blocks asleep, their move 0, <=1p <=1n <=0.1u <=1u more")
for d in sys.argv[2:]:
    n=os.path.basename(d).replace(".txt","").replace(".tran","")
    try: r=subprocess.run([prog,d,"t.o","workers=1","repeats=1"],capture_output=True,text=True,timeout=400)
    except subprocess.TimeoutExpired: print(n,"over"); continue
    P={}; steps=0
    for l in r.stderr.split("\n"):
        if l.startswith("TRACE steps"): steps=int(l.split()[2])
        elif l.startswith("TRACE"):
            w=l.split(); f=dict(zip(w[2:-7:2],map(int,w[3:-6:2]))) if False else {k:int(v) for k,v in re.findall(r"([a-z_]+) (\d+)",l.split(" still ")[0])}
            f["still"]=[int(x) for x in re.findall(r"\d+",l.split(" still ")[1])]; P[w[1]]=f
    if not P: print(n,"no replay"); continue
    s=lambda k: sum(p[k] for p in P.values())
    aw=s("awake"); looks=s("looks"); tr=s("tested")/looks; still=[sum(p["still"][i] for p in P.values()) for i in range(6)]
    z=lambda k: P.get(k,{}).get("awake",0)
    pl=lambda k: 100*z(k)/max(1,P.get(k,{}).get("tested",1))
    print(f"{n[:21]:22}{tr:7.0f}{steps:7}{looks/steps:6.2f} | awake% {pl('first'):5.1f}{pl('between'):6.1f}{pl('last'):6.1f}  share {100*z('first')/aw:4.0f}{100*z('between')/aw:4.0f}{100*z('last')/aw:4.0f} | {100*s('line_stood')/aw:9.1f}%{100*s('curve_stood')/aw:6.1f}%{100*s('line_in_tolerance')/aw:6.1f}% | {100*s('far')/aw:4.0f}%{100*s('unmeasured')/aw:6.0f}%{100*s('curved')/aw:6.0f}% | {100*s('asleep')/s('blocks'):5.1f}% "+" ".join(f"{100*x/max(1,s('blocks')):.0f}" for x in still),flush=True)
    for k in ("first","between","last"):
        if k in P and P[k]["awake"]: tot.append((n,k,P[k]["line_stood"]/P[k]["awake"],P[k]["curve_stood"]/P[k]["awake"]))
print("by place, line stood and curve stood, share of that place's evaluations")
for n in dict.fromkeys(t[0] for t in tot): print(f"{n[:21]:22}"+"  ".join(f"{k} {100*a:.0f} {100*b:.0f}" for m,k,a,b in tot if m==n))
