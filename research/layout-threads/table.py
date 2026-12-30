import sys
key=None; r={}
for l in open(sys.argv[1]):
    if l.startswith("== "): key=l.split()[2]; r[key]={}
    elif l.startswith("clock "):
        w=l.split(); r[key][w[1]]={k:int(v) for k,v in zip(w[2::2],w[3::2]) if v.isdigit()}
    elif l.startswith("bytes"): r[key]["b"]=l.split()[1]
for k in ("w1","w2","w4","w8","w16"):
    if k not in r or "b" not in r[k]: continue
    d=[v for n,v in r[k].items() if n!="b" and "." not in n and n!="whole"]
    p=sum(x["alone"]+x["critical"] for x in d)/1e9; a=sum(x["alone"] for x in d)/1e9; w=sum(x["alone"]+x["work"] for x in d)/1e9
    o=r[k]["solve.behind_own"]; h=r[k]["solve.behind_held"]; m={"alone":sum(r[k][n]["alone"] for n in r[k] if n.startswith("make.own") or n=="make.refill")}
    print(k, r[k]["b"], f"chain {p:.1f} alone {a:.1f} work {w:.1f} at work {w/p:.2f} | own solves {(o['alone']+o['critical'])/1e9:.1f} held {(h['alone']+h['critical'])/1e9:.1f} makings {m['alone']/1e9:.1f}")
