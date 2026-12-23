# stress the torn start: a hot mesh. usage: mesh1.py <vin> <rail ohms>
import importlib.util,subprocess,re,sys
spec=importlib.util.spec_from_file_location("compare","/home/claude/work/circuit-core/research/vs-ngspice/compare.py")
c=importlib.util.module_from_spec(spec); spec.loader.exec_module(c)
E="/home/claude/work/r5/timeloop/exp/"; vin,rail=float(sys.argv[1]),float(sys.argv[2]); NG=E+"bin/ngspice-tl"
def run(deck,env):
    import os
    open(E+"out/m1.cir","w").write(deck); r=subprocess.run([NG,"-b",E+"out/m1.cir"],capture_output=True,text=True,env=dict(os.environ,**env)); o=r.stdout
    v={m[1]:float(m[2]) for m in re.finditer(r"^(\S+) = ([-+0-9.eE]+)$",o,re.M)}
    return v,re.search(r"Total iterations = (\d+)",o).group(1),("gmin" in (o+r.stderr).lower() and "gmin stepping" or ""), re.search(r"TL dc evals=(\d+)",r.stderr).group(1)
one,it1,_,_=run(c.chain(24,False,vin=vin).ngspice_deck("x"),{})
g=c.grid(24,24,4); g.sources=[(n,p,m,(k,vin if n=="vin" else v),a) for n,p,m,(k,v),a in g.sources]
g.resistors=[(a,b,rail if r==0.5 else r) for a,b,r in g.resistors]
def x0(n):
    if n=="in": return vin
    if n[:2]=="pv": return 1.2
    if n[:2]=="pg": return 0.0
    f=n[1:].split("_"); return one["o"+f[1]] if n[0]=="o" else one["o%d"%(int(f[1])-1)]
open(E+"out/m1.x0","w").write("\n".join(f"{n} {x0(n)!r}" for n in g.nodes)+"\n")
d=g.ngspice_deck("x"); a,ia,la,ea=run(d,{}); b,ib,lb,eb=run(d,{"TL_X0":E+"out/m1.x0"}); 
br,ir,lr,er=run(d,{"TL_X0":E+"out/m1.x0","TL_DELTA":"1e-6"})
drop=max(1.2-a[n] for n in a if n.startswith("pv"))
k=[n for n in g.nodes if n in a and n in b]
print(f"vin {vin} rail {rail} ohm: max rail drop {drop*1e3:.3g} mV; ngspice's own start {ia} iterations {la}; torn-rail start {ib} {lb}; max dv/tol {max(abs(a[n]-b[n])/(1e-3*abs(a[n])+1e-6) for n in k):.3g}; one-row solve {it1} it; replay evals {er} of {eb}")
