"""Why does the capacitor-free mesh take 60 iterations, not 50 (main) or 44 (parity)? Perturb what must not matter and count.
Variants: resistor lines shuffled; every resistor scaled by 1+1e-12*rand; capacitors only to ground (no coupling); only the coupling ones."""
import random,subprocess,sys
B="/home/claude/work/r5/runtime/out/desc/"; O="/home/claude/work/r5/check/runtime/"
D={"main":"/home/claude/work/parity-baseline/release-probe/bin/vs-driver","parity":"/home/claude/work/cc-parity/research/vs-ngspice/zig-out/release-probe/bin/vs-driver"}
def go(d,lines,tag):
    p=O+"tmp.txt"; open(p,"w").writelines(lines); a=O+"tmp.ans"
    r=subprocess.run([d,p,a,"workers=1","repeats=1"],capture_output=True,text=True)
    if r.returncode: return tag,"FAILED",r.stderr[-200:]
    o={}
    for l in open(a):
        f=l.split()
        if f[0] in("iterations",): o["it"]=int(f[1])
        if f[0]=="region" and f[1]=="factor": o["pairs"]=int(f[3])//int(f[2])
        if f[0]=="run_ns": o["ms"]=int(f[1])/1e6
    return tag,o["it"],o.get("pairs"),round(o["ms"])
full=open(B+"op_mesh_1k.txt").readlines(); no=open(B+"op_mesh_1k_nocap.txt").readlines()
def shuf(ls,s):
    rs=[l for l in ls if l.startswith("r ")]; random.Random(s).shuffle(rs); it=iter(rs); return [next(it) if l.startswith("r ") else l for l in ls]
def nudge(ls,s,e):
    g=random.Random(s); out=[]
    for l in ls:
        if l.startswith("r "): f=l.split(); f[3]=repr(float(f[3])*(1+e*g.uniform(-1,1))); l=" ".join(f)+"\n"
        out.append(l)
    return out
def shufnode(ls,s):
    rs=[l for l in ls if l.startswith("node ")]; random.Random(s).shuffle(rs); it=iter(rs); return [next(it) if l.startswith("node ") else l for l in ls]
V=[]
for nm,b in(("caps",full),("nocap",no)):
    V.append((nm,b))
    for s in(1,2,3): V.append((f"{nm} nudge1e-12 #{s}",nudge(b,s,1e-12)))
    for s in(1,2,3): V.append((f"{nm} R lines shuffled #{s}",shuf(b,s)))
    for s in(1,2): V.append((f"{nm} nodes shuffled #{s}",shufnode(b,s)))
V.append(("caps to ground only",[l for l in full if not(l.startswith("c ") and l.split()[2]!="0")]))
V.append(("coupling caps only",[l for l in full if not(l.startswith("c ") and l.split()[2]=="0")]))
for n in(sys.argv[1:] or D):
    for t,l in V: print(n,*go(D[n],l,t),flush=True)
