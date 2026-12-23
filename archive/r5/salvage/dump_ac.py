import importlib.util, os, subprocess, sys
p="/home/claude/work/circuit-core/research/vs-ngspice/compare.py"
sys.dont_write_bytecode=True
s=importlib.util.spec_from_file_location("compare",p); m=importlib.util.module_from_spec(s); s.loader.exec_module(m)
D="/home/claude/work/r5/salvage/data"
d=m.with_analysis(m.inverting_chain(500),("ac","vin",13,1e6,1e11))
open(f"{D}/ac_amp_1k.cir","w").write(d.ngspice_deck(f"{D}/ac_amp_1k.out"))
e=dict(os.environ); e["R5_DUMP"]=f"{D}/ac_amp_1k.bin"
r=subprocess.run(["nice","-n","19","/home/claude/work/r5/solver/dump/ngspice-dump","-b",f"{D}/ac_amp_1k.cir"],capture_output=True,text=True,env=e)
print(r.returncode,os.path.getsize(f"{D}/ac_amp_1k.bin")>>20,"MB")
