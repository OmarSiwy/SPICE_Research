# ngspice waveforms of every node (serial build) for the replay grid and the check.
import sys,subprocess; sys.dont_write_bytecode=True
sys.path.insert(0,"/home/claude/work/circuit-core/research/vs-ngspice")
import compare as c
for name in ["tran_chain_100","tran_post_200"]:
    d=c.CASES[name](); d.watch=list(d.nodes)
    open(f"cases/{name}.all.cir","w").write(d.ngspice_deck(f"/home/claude/work/r5/small/out/{name}.wave"))
    r=subprocess.run([c.NGSPICE,"-b",f"cases/{name}.all.cir"],capture_output=True,text=True); print(r.returncode, r.stdout[-300:])
