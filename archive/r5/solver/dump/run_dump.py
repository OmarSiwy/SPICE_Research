"""Writes each case's ngspice deck (compare.py's own description) and runs the
dumping ngspice on it. Usage: python3 -I run_dump.py <case>... [nodump]"""
import importlib.util, os, subprocess, sys
p="/home/claude/work/circuit-core/research/vs-ngspice/compare.py"
s=importlib.util.spec_from_file_location("compare",p); m=importlib.util.module_from_spec(s); sys.dont_write_bytecode=True; s.loader.exec_module(m)
H="/home/claude/work/r5/solver"
nod="nodump" in sys.argv
for c in [a for a in sys.argv[1:] if a!="nodump"]:
    d=m.CASES[c](); deck=f"{H}/data/{c}.cir"; open(deck,"w").write(d.ngspice_deck(f"{H}/data/{c}.out"))
    e=dict(os.environ); e.pop("R5_DUMP",None)
    if not nod: e["R5_DUMP"]=f"{H}/data/{c}.bin"
    r=subprocess.run([f"{H}/dump/ngspice-dump","-b",deck],capture_output=True,text=True,env=e)
    keep=[l for l in (r.stdout+r.stderr).splitlines() if l.startswith("R5") or "Total analysis" in l or "Total iter" in l or "Matrix" in l or "Transient" in l]
    print(c,r.returncode," | ".join(keep))
