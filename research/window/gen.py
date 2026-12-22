# Decks, core descriptions and reference waveforms (every node) from compare.py (read-only import).
import sys,subprocess,os,time; sys.dont_write_bytecode=True
sys.path.insert(0,"/home/claude/work/circuit-core/research/vs-ngspice")
import compare as c
NG="/home/claude/work/base-ng/build/src/ngspice"
H="/home/claude/work/r5/window"
for name in sys.argv[1:]:
    d=c.CASES[name](); d.watch=list(d.nodes)
    open(f"{H}/decks/{name}.txt","w").write(d.core_text())
    open(f"{H}/decks/{name}.cir","w").write(d.ngspice_deck(f"{H}/ref/{name}.wave"))
    t=time.time(); r=subprocess.run([NG,"-b",f"{H}/decks/{name}.cir"],capture_output=True,text=True,env=dict(os.environ,STEPLOG=f"{H}/ref/{name}.steps"))
    import re
    s=r.stdout+r.stderr
    g=lambda k:(re.search(k+r"\s*=\s*([\d.]+)",s) or [0,"?"])[1]
    print(name,r.returncode,"acc",g("Accepted timepoints"),"rej",g("Rejected timepoints"),"iters",g("Transient iterations"),"all",g("Total iterations"),f"{time.time()-t:.1f}s",flush=True)
