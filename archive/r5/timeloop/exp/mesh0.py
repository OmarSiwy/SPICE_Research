import importlib.util,subprocess,re
spec=importlib.util.spec_from_file_location("compare","/home/claude/work/circuit-core/research/vs-ngspice/compare.py")
c=importlib.util.module_from_spec(spec); spec.loader.exec_module(c)
E="/home/claude/work/r5/timeloop/exp/"
open(E+"out/c24.cir","w").write(c.chain(24,False).ngspice_deck("x"))
o=subprocess.run([E+"bin/ngspice-tl","-b",E+"out/c24.cir"],capture_output=True,text=True).stdout
v={m[1]:float(m[2]) for m in re.finditer(r"^(\S+) = ([-+0-9.eE]+)$",o,re.M)}
def x0(name):
    if name=="in": return 0.0
    if name.startswith("pv"): return 1.2
    if name.startswith("pg"): return 0.0
    f=name[1:].split("_")
    return v["o"+f[1]] if name[0]=="o" else v["o%d"%(int(f[1])-1)]
nodes=open(E+"decks/op_mesh_1k.nodes").read().split()
open(E+"out/mesh.x0","w").write("\n".join(f"{n} {x0(n)!r}" for n in nodes)+"\n")
# chains: every stage from ideal logic levels, and from the exact solution of the first stages repeated
for k,s in (("op_chain_100",50),("op_chain_1k",500),("op_chain_10k",5000)):
    open(E+f"out/{k}.x0","w").write("vdd 1.2\nin 0\n"+"\n".join(f"o{i} {1.2 if i%2==0 else 0.0}" for i in range(s))+"\n")
