# Writes the core description and the ngspice deck of each small case, from compare.py of the repository (read-only import).
import sys; sys.dont_write_bytecode=True
sys.path.insert(0,"/home/claude/work/circuit-core/research/vs-ngspice")
import compare as c
for name in ["op_chain_100","tran_chain_100","tran_post_200","dc_sweep_64","dc_sweep_1024"]:
    d=c.CASES[name]()
    open(f"cases/{name}.txt","w").write(d.core_text())
    d.watch=[n for n in d.nodes]
    open(f"cases/{name}.all.txt","w").write(d.core_text())
    d=c.CASES[name]()
    open(f"cases/{name}.cir","w").write(d.ngspice_deck(f"/home/claude/work/r5/small/out/{name}.ng"))
