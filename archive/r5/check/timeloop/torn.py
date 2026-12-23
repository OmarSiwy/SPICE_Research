"""R2 checked. (a) the start as the core would make it: the mesh with every rail net contracted to one node goes through the parity
branch's own driver (its P4 pass + Newton), the voltages are copied back to the members, and ngspice starts from them.
(b) rails that drop: a bleed resistor at every tap (real IR drop at DC). (c) noise on the start."""
import importlib.util,subprocess,re,sys,os,random
spec=importlib.util.spec_from_file_location("compare","/home/claude/work/circuit-core/research/vs-ngspice/compare.py"); sys.dont_write_bytecode=True
c=importlib.util.module_from_spec(spec); spec.loader.exec_module(c)
O="/home/claude/work/r5/check/timeloop/"; NG="/home/claude/work/r5/timeloop/exp/bin/ngspice-tl"; DRV="/home/claude/work/cc-parity/research/vs-ngspice/zig-out/release-probe/bin/vs-driver"
def ng(deck,env={}):
    open(O+"t.cir","w").write(deck); r=subprocess.run([NG,"-b",O+"t.cir"],capture_output=True,text=True,env=dict(os.environ,**env)); o=r.stdout
    v={m[1]:float(m[2]) for m in re.finditer(r"^(\S+) = ([-+0-9.eE]+)$",o,re.M)}; it=re.search(r"Total iterations = (\d+)",o)
    return v,int(it[1]) if it else -1,"gmin" in (o+r.stderr).lower()
def mesh(vin,rail,bleed):
    g=c.grid(24,24,4); g.sources=[(n,p,m,(k,vin if n=="vin" else v),a) for n,p,m,(k,v),a in g.sources]
    g.resistors=[(a,b,rail if r==0.5 else r) for a,b,r in g.resistors]
    if bleed: g.resistors+=[(f"pv{i}_{j}",f"pg{i}_{j}",bleed) for i in range(24) for j in range(24)]
    return g
def torn(vin):
    """Contract every pv* and pg* net to its source's node; run the core."""
    g=mesh(vin,0.5,0); m=lambda n:"pv0_0" if n[:2]=="pv" else "pg0_0" if n[:2]=="pg" else n
    out=[]
    for l in g.core_text().splitlines():
        f=l.split()
        if f[0]=="c": continue
        if f[0]=="node" and m(f[1])!=f[1]: continue
        if f[0]=="r":
            f[1],f[2]=m(f[1]),m(f[2])
            if f[1]==f[2]: continue
        if f[0]=="m": f[2:]=[m(x) for x in f[2:]]
        out.append(" ".join(f))
    p=O+"torn.txt"; open(p,"w").write("\n".join(out)+"\n"); a=O+"torn.ans"; r=subprocess.run([DRV,p,a,"workers=1","repeats=3"],capture_output=True,text=True)
    if r.returncode: sys.exit(r.stderr[-800:])
    v={};info=[]
    for l in open(a):
        f=l.split()
        if not f: continue
        if f[0]=="columns": cols=f[1:]
        if f[0]=="row": row=[float(x) for x in f[1:]]
        if f[0] in("iterations","run_ns","initialiser","continuation") or f[:2] in(["region","evaluate"],["region","symbolic"]): info.append(" ".join(f))
    if len(cols)==len(row)+1: cols=cols[1:]
    v={k[2:-1] if k.startswith("v(") else k:x for k,x in zip(cols,row)}; return g,v,m,info
def x0file(g,v,m,noise=0,seed=1,rail=None):
    r=random.Random(seed); f=O+"t.x0"; w=open(f,"w")
    for n in g.nodes: w.write(f"{n} {(rail[n] if rail and n in rail else v[m(n)])+noise*r.uniform(-1,1)!r}\n")
    w.close(); return {"TL_X0":f}
def err(a,b): return max(abs(a[n]-b[n])/(1e-3*max(abs(a[n]),abs(b[n]))+1e-6) for n in a if n in b and not n.startswith("v") )
if __name__=="__main__":
    starts={}
    for vin in(0.0,0.55):
        g,v,m,info=torn(vin); starts[vin]=(v,m); print(f"core on the torn mesh, vin {vin}:",*info,sep="\n   "); miss=[n for n in g.nodes if m(n) not in v]; print("   nodes without a value:",len(miss),flush=True)
        d=mesh(vin,.5,0).ngspice_deck("x"); a,ia,ga=ng(d); b,ib,gb=ng(d,x0file(g,v,m)); print(f"   ngspice own start {ia} it; core's torn start {ib} it; worst difference {err(a,b):.2g} tol",flush=True)
        for noise in(1e-4,1e-3,1e-2,5e-2):
            print(f"   start with +-{noise:g} V noise:",*(ng(d,x0file(g,v,m,noise,s))[1] for s in(1,2,3)),flush=True)
    for vin,rail,bleed in((0.,.5,1e5),(0.,.5,3e4),(0.,.5,1e4),(0.,.5,5e3),(0.,.5,2e3),(0.,.5,1e3),(.55,.5,1e4),(.55,.5,2e3),(.55,100,0),(.55,1000,0)):
        g=mesh(vin,rail,bleed); v,m=starts[vin]; d=g.ngspice_deck("x"); a,ia,ga=ng(d); b,ib,gb=ng(d,x0file(g,v,m)); drop=max(1.2-a[n] for n in a if n.startswith("pv"))
        # better start: rails at their true (here: solved) values
        rl={n:a[n] for n in a if n[:2] in("pv","pg")}; e,ie,ge=ng(d,x0file(g,v,m,rail=rl))
        print(f"vin {vin} rail {rail} bleed {bleed:g}: drop {drop*1e3:.3g} mV; ngspice {ia}{' gmin' if ga else ''}; torn start {ib}{' gmin' if gb else ''} ({err(a,b):.2g} tol); torn start + true rail voltages {ie}",flush=True)
