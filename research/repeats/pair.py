"""pair.py <circuit-spice> <deck>... | @<a file of paths>   each deck with `.option fold=0` and as it is, one thread: elements, exit, instructions, warnings, and the furthest a column is apart, of its own largest
(volts: of the plot's). AT_ONCE=<runs side by side>. The counts of docs/DECISIONS.md FO1 on whole decks are its; what a run's words say otherwise is printed too."""
import os,re,subprocess,sys,tempfile
import warnings
from concurrent.futures import ThreadPoolExecutor
import numpy as np
from folded import PERF

warnings.simplefilter("ignore")  # a column of numbers that are none
prog=os.path.abspath(sys.argv[1])
def run(text,at):
    open(at+".cir","w").write(text)
    d=subprocess.run(["timeout","500",PERF,"stat","-x,","-e","instructions:u","-o",at+".n",prog,at+".cir","threads=1","out="+at+".csv"],capture_output=True,text=True,errors="replace")
    n=next((float(l.split(",")[0]) for l in open(at+".n") if "instructions" in l and l[0].isdigit()),0)/1e6; plots=[]
    for k in range(1,20):
        p=at+".csv"+(f".{k}" if k>1 else "")
        if not os.path.exists(p): break
        plots.append((open(p).readline().strip().lower().split(","),np.genfromtxt(p,delimiter=",",skip_header=1,ndmin=2)))
    warns=sorted(re.sub(r"^\S*?:\d+: |\d+\.\d+|[\d.]+%","",l) for l in (d.stdout+d.stderr).split("\n") if re.search("warning|refused|NOT COMPLETE|error",l))
    return plots,n,warns,d.returncode,re.search(r"folded: (\d+) .* as (\d+)",d.stdout),d.stdout+d.stderr
def one(deck):
    text=open(deck,errors="replace").read(); first,rest=text.split("\n",1); here=os.path.dirname(os.path.abspath(deck))
    rest=re.sub(r'(?mi)^(\.(?:include|inc|lib)\s+["\']?)(?![/"\'])',lambda m:m[1]+here+"/",rest)
    with tempfile.TemporaryDirectory(dir="/dev/shm",prefix="pair.") as t:
        a,na,wa,ca,_,ta=run(first+"\n.option fold=0\n"+rest,t+"/w"); b,nb,wb,cb,s,tb=run(first+"\n* as it is\n"+rest,t+"/f")
        line=f"{os.path.basename(deck):34}"+(f"{s[1]:>7} to {s[2]:>5}" if s else "        whole   ")+f" exit {ca} {cb} {na:9.0f} {nb:9.0f} M {na/max(nb,1e-9):7.2f}"
        if ca!=cb or wa!=wb: line+=" OTHER WORDS "+str([w for w in wa if w not in wb][:2])+str([w for w in wb if w not in wa][:2])
        if len(a)!=len(b): return line+f" PLOTS {len(a)} {len(b)}"
        worst=(0,"")
        for k,((h,w),(g,v)) in enumerate(zip(a,b)):
            if h!=g or w.shape!=v.shape: return line+f" OTHER SHAPE {w.shape} {v.shape}"
            if w.size==0: continue
            vs=[i for i,x in enumerate(h) if x.startswith("v(")]; big=np.nanmax(np.abs(w[:,vs])) if vs else 1
            with np.errstate(all="ignore"):
                own=np.nanmax(np.abs(w),axis=0); d=np.nanmax(np.abs(np.where(w==v,0,w-v)),axis=0)
            for i,x in enumerate(h):
                pair=i^1 if h[0].endswith("_re") else i
                size=big if i in vs else max(own[i],own[pair] if pair<len(h) else 0,1e-30)
                if x.startswith("i(") and size<1e-9: continue
                if d[i]/size>worst[0]: worst=(d[i]/size,f"{x} of plot {k+1}")
        return line+(" same" if worst[0]==0 else f" apart {worst[0]:.2g} at {worst[1]}")
with ThreadPoolExecutor(int(os.environ.get("AT_ONCE","4"))) as pool:
    for l in pool.map(one,[d for a in sys.argv[2:] for d in (open(a[1:]).read().split() if a[0]=="@" else [a])]): print(l,flush=True)
