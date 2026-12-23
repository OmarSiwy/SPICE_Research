import importlib.util,os,sys
spec=importlib.util.spec_from_file_location("compare","/home/claude/work/circuit-core/research/vs-ngspice/compare.py")
c=importlib.util.module_from_spec(spec); spec.loader.exec_module(c)
D="/home/claude/work/r5/timeloop/exp/decks"; os.makedirs(D,exist_ok=True)
for n in c.CASES:
    d=c.CASES[n](); 
    if n.startswith(("tran","dc")): d.watch=list(d.nodes)[:400] if len(d.nodes)>400 else list(d.nodes)
    open(f"{D}/{n}.cir","w").write(d.ngspice_deck(f"@OUT@"))
    open(f"{D}/{n}.nodes","w").write("\n".join(d.nodes))
