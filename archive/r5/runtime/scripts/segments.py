"""R7, the operating point of a chain from segments solved for both rail values of their input.
KILL LINE (set before running): every segment's solved nodes, once the right rail is picked, lie within ngspice's
tolerance (1e-3 |v| + 1e-6 V) of the true operating point, so the final Newton takes the same 2 iterations."""
import os,re,subprocess
R="/home/claude/work/r5/runtime"; D="/home/claude/work/parity-baseline/release/bin/vs-driver"
def op(text,tag):
    p=f"{R}/out/seg.{tag}.txt"; a=f"{R}/out/seg.{tag}.out"; open(p,"w").write(text); subprocess.run([D,p,a,"workers=1","repeats=1"],check=True,stdout=subprocess.DEVNULL)
    c=v=None; it=None
    for l in open(a):
        f=l.split()
        if f[0]=="columns": c=f[2:] if f[1]=="all" else f[1:]
        if f[0]=="row": v=[float(x) for x in f[1:]]
        if f[0]=="iterations": it=f[1]
    os.remove(p); os.remove(a); return dict(zip(c,v)),it
base=open(f"{R}/out/desc/op_chain_100.txt").read(); full,it=op(base,"full"); print("whole chain: Newton iterations after P4",it)
print({k:full[k] for k in ("v(o0)","v(o1)","v(o2)","v(o3)")})
stages=50; seg=8; worst=0
card=[l for l in base.splitlines() if l.startswith("card")]
for s in range(1,seg):
    a,b=s*stages//seg,(s+1)*stages//seg; n=b-a; sols={}
    for rail in (0.0,1.2):
        t=["node vdd","node in"]+[f"node o{k}" for k in range(a,b)]+[re.sub(r"bsim4va \d+",f"bsim4va {n}",l) for l in card]+["vdc vdd 0 1.2",f"vdc in 0 {rail}"]
        for k in range(a,b):
            g="in" if k==a else f"o{k-1}"; t+=[f"m pch o{k} {g} vdd vdd",f"m nch o{k} {g} 0 0"]
        sols[rail],_=op("\n".join(t+["op"])+"\n",f"{s}.{rail}")
    true_in=full[f"v(o{a-1})"]; pick=min(sols,key=lambda r:abs(r-true_in)); w=max(abs(sols[pick][f"v(o{k})"]-full[f"v(o{k})"])/(1e-3*abs(full[f"v(o{k})"])+1e-6) for k in range(a,b)); worst=max(worst,w)
    print(f"segment {s}: input {true_in:.9f} V, rail {pick}, worst node error / tolerance {w:.2e}")
print("worst",worst)
