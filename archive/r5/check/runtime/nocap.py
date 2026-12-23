"""op_mesh_1k with and without its capacitors (zero in DC): same answers? how much factor time?
KILL LINE (set before running): build only if the factor's pairs fall 2x and every node agrees within ngspice's tolerance."""
import os,subprocess,statistics as S
R="/home/claude/work/r5/runtime"
D={"main":"/home/claude/work/parity-baseline/release-probe/bin/vs-driver","parity":"/home/claude/work/cc-parity/research/vs-ngspice/zig-out/release-probe/bin/vs-driver"}
def go(d,c):
    a=f"/home/claude/work/r5/check/runtime/ans.nocap"; subprocess.run([d,f"{R}/out/desc/{c}.txt",a,"workers=1","repeats=1"],check=True,stdout=subprocess.DEVNULL)
    o={}; 
    for l in open(a):
        f=l.split()
        if f[0]=="region": o[f[1]]=[int(x) for x in f[2:]]
        if f[0]=="run_ns": o["run"]=int(f[1])
        if f[0]=="iterations": o["it"]=f[1:]
        if f[0]=="columns": cols=f[2:] if f[1]=="all" else f[1:]
        if f[0]=="row": v=[float(x) for x in f[1:]]
    o["v"]=dict(zip(cols,v)); return o
for n,d in D.items():
    r={c:[go(d,c) for _ in range(3)] for c in ("op_mesh_1k","op_mesh_1k_nocap")}
    for c,x in r.items():
        print(n,c,"run ms",round(S.median(o["run"] for o in x)/1e6,1),"factor ms",round(S.median(o["factor"][2] for o in x)/1e6,1),"factors",x[0]["factor"][0],"pairs/factor",x[0]["factor"][1]//x[0]["factor"][0],"solve ms",round(S.median(o["solve"][2] for o in x)/1e6,1),"symbolic ms",round(S.median(o["symbolic"][2] for o in x)/1e6,1),"assemble",round(S.median(o["assemble"][2] for o in x)/1e6,1),"it",x[0]["it"])
    a,b=(r[c][0]["v"] for c in r); w=max((abs(a[k]-b[k])/(1e-3*max(abs(a[k]),abs(b[k]))+(1e-6 if k.startswith("v(") else 1e-12)),k) for k in a if k in b); print("  worst difference over tolerance",w, "max |dV|",max(abs(a[k]-b[k]) for k in a if k.startswith("v(")))
