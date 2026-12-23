"""ngspice's matrices of busy and larger cases, cut short; the dump binary is round 5 solver's. python3 -I dump.py"""
import importlib.util, os, subprocess, sys
p="/home/claude/work/circuit-core/research/vs-ngspice/compare.py"
sys.dont_write_bytecode=True
s=importlib.util.spec_from_file_location("compare",p); m=importlib.util.module_from_spec(s); s.loader.exec_module(m)
D="/home/claude/work/r5/salvage/data"
cut={"logic_1k":0.10e-9,"sram_1k":0.33e-9,"sampler_1k":0.30e-9,"tran_post_2k":0.05e-9,"sram_10k":0.03e-9,"logic_10k":0.03e-9,"ring_1k":0.12e-9}
for c in sys.argv[1:] or cut:
    d=m.CASES[c]()
    if c in cut: d.analysis=(d.analysis[0],d.analysis[1],cut[c])
    if d.watch is m.SWINGING: d.watch=d.nodes[:2]
    deck=f"{D}/{c}.cir"; open(deck,"w").write(d.ngspice_deck(f"{D}/{c}.out"))
    e=dict(os.environ); e["R5_DUMP"]=f"{D}/{c}.bin"
    r=subprocess.run(["nice","-n","19","/home/claude/work/r5/solver/dump/ngspice-dump","-b",deck],capture_output=True,text=True,env=e)
    print(c,r.returncode,os.path.getsize(f"{D}/{c}.bin")>>20,"MB",[l for l in (r.stdout+r.stderr).splitlines() if "Total analysis" in l or "Total iter" in l],flush=True)
