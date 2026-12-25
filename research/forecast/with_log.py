"""with_log.py <circuit-core> <calibration.zon> <folder of dumps> <scratch folder>: what each circuit of `kinds` is told once the log holds one run of
every other family (strangers), or of itself. The runs are made for their records alone; their times are replaced by the quiet medians of logs/first-day-kinds.jsonl."""
import json,os,re,subprocess,sys,statistics as st,shutil
B, calibration, D, store = sys.argv[1:5]; D += "/"; HERE = os.path.dirname(os.path.abspath(__file__))
shutil.rmtree(store,ignore_errors=True); os.makedirs(store); shutil.copy(calibration,store+"/calibration.zon"); log=store+"/runs.log"
took={}
for l in open(HERE+"/logs/first-day-kinds.jsonl"): r=json.loads(l); took.setdefault((r["circuit"],r["threads"]),[]).append(r["taken_seconds"])
took={k:st.median(v) for k,v in took.items()}; names=sorted({n for n,_ in took})
fam=lambda n: re.sub(r"^[nuvw]_|_(\d+k?|\dv\d|t50|rc|wires(_1v0)?|use|many|long)","",n)
rec={}
for n in names:
    if os.path.exists(log): os.remove(log)
    subprocess.run([B,"run",D+n+".txt","store="+store,"threads=1"],capture_output=True)
    t=open(log).read().strip(); f=lambda k:float(re.search(rf"\.{k} ?= ?([-+0-9.eE]+)",t)[1]); setup=max(0,f("taken_seconds")-f("simulated_seconds")); q=took[n,1]
    rec[n]=re.sub(r"(\.simulated_seconds ?= ?)[-+0-9.eE]+",lambda m:m[1]+repr(max(q-min(setup,q/2),q/20)),re.sub(r"(\.taken_seconds ?= ?)[-+0-9.eE]+",lambda m:m[1]+repr(q),t))
out={}
for who in ("strangers","itself"):
    x=[];inside=[];wide=[]
    for n in names:
        open(log,"w").write("\n".join(rec[o] for o in names if (fam(o)!=fam(n) if who=="strangers" else o==n))+"\n")
        for t in (1,4):
            j=json.loads(subprocess.run([B,"estimate",D+n+".txt","store="+store,f"threads={t}","--json"],capture_output=True,text=True).stdout); s=j["options"][0]["seconds"]; k=took[n,t]
            x.append((s["middle"]/k,n,t)); inside.append(s["low"]<=k<=s["high"]); wide.append(s["high"]/s["low"])
    v=[a for a,_,_ in x]; print(who,len(v),"within 1.5:",sum(1/1.5<=a<=1.5 for a in v),"inside:",sum(inside),f"median {st.median(v):.2f}, range high over low {st.median(wide):.1f}"); print("  worst:",[(n,t,round(a,2)) for a,n,t in sorted(x)[:4]+sorted(x)[-6:]])
