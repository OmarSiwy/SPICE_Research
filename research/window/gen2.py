# Variants: a longest step set by the run length (_t50: tstep 50 ps), RC wires (_rc), and the fine reference of each case.
import sys,subprocess,os,re,time; sys.dont_write_bytecode=True
sys.path.insert(0,"/home/claude/work/circuit-core/research/vs-ngspice")
import compare as c
NG="/home/claude/work/base-ng/build/src/ngspice"; H="/home/claude/work/r5/window"
def wires(d,seg=3):
    gates={t[2] for t in d.transistors}; outs={t[1] for t in d.transistors}|{t[3] for t in d.transistors}; src={s[1] for s in d.sources}; m={}
    for n in sorted((gates&outs)-src-{"0"}):
        a=n
        for k in range(seg):
            w=f"{n}_w{k}"; d.r(a,w,100.0); d.c(w,"0",0.5e-15); a=w
        m[n]=a
    d.transistors=[(t[0],t[1],m.get(t[2],t[2]),t[3],t[4]) for t in d.transistors]; return d
def make(name):
    base=name.replace("_rc","").replace("_t50","").replace("_t20",""); d=c.CASES[base]()
    if "_rc" in name: d=wires(d)
    if "_t50" in name: d.analysis=("tran",50e-12,d.analysis[2])
    if "_t20" in name: d.analysis=("tran",20e-12,d.analysis[2])
    d.watch=list(d.nodes); return d
for name in sys.argv[2:]:
    d=make(name); fine=sys.argv[1]=="fine"; out=f"{H}/ref/{name}.{'fine' if fine else 'wave'}"
    if not fine: open(f"{H}/decks/{name}.txt","w").write(d.core_text())
    p=f"{H}/decks/{name}{'.fine' if fine else ''}.cir"; open(p,"w").write(d.ngspice_deck(out,fine=fine))
    t=time.time(); r=subprocess.run([NG,"-b",p],capture_output=True,text=True,env=dict(os.environ,**({} if fine else dict(STEPLOG=f"{H}/ref/{name}.steps"))))
    s=r.stdout+r.stderr; g=lambda k:(re.search(k+r"\s*=\s*([\d.]+)",s) or [0,"?"])[1]
    print(name,r.returncode,"unk",len(d.nodes),"acc",g("Accepted timepoints"),"rej",g("Rejected timepoints"),"iters",g("Transient iterations"),f"{time.time()-t:.1f}s",flush=True)
