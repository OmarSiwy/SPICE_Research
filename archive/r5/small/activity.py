# Share of transistors any of whose terminals moved by more than delta between accepted ngspice points
# (the first Newton iterate's test of the sleeping rule) on round 4's pre-layout decks and on the case itself.
import re,subprocess,numpy as np,sys
NG="/home/claude/work/r4/oracle/ng/bin/ngspice"; D="/home/claude/work/r4/oracle/decks/"
def flat(lines):
    subs={};cur=None;top=[]
    for l in lines:
        t=l.split()
        if not t: continue
        k=t[0].lower()
        if k==".subckt": cur=t[1].lower();subs[cur]=([x.lower() for x in t[2:]],[]);continue
        if k==".ends": cur=None;continue
        (subs[cur][1] if cur else top).append(l)
    dev=[]
    def walk(ls,pre,m):
        for l in ls:
            t=l.split();c=t[0][0].lower()
            f=lambda n:m.get(n.lower(),n.lower() if n=="0" or not pre else pre+n.lower())
            if c=="m":dev.append([f(n) for n in t[1:5]])
            if c=="x":
                s=t[-1].lower();ports,body=subs[s];walk(body,pre+t[0].lower()+".",dict(zip(ports,[f(n) for n in t[1:-1]])))
    walk(top,"",{});return dev
def raw(p):
    b=open(p,"rb").read();i=b.index(b"Binary:\n");h=b[:i].decode()
    nv=int(re.search(r"No. Variables: (\d+)",h)[1]);np_=int(re.search(r"No. Points: (\d+)",h)[1])
    names=[l.split()[1] for l in h.split("Variables:\n")[1].splitlines()[:nv]]
    return names,np.frombuffer(b[i+8:],float,nv*np_).reshape(np_,nv)
for f in sys.argv[1:]:
    src=open(D+f+".sp").read().splitlines()
    src=[l for l in src if not l.lower().startswith((".save",".end\n"))and l.lower()!=".end"]
    # drop an existing control block
    out=[];c=False
    for l in src:
        if l.lower().startswith(".control"):c=True
        if not c:out.append(l)
        if l.lower().startswith(".endc"):c=False
    # subckt internal ".end" lines survive as .ends
    p="/tmp/act.cir";open(p,"w").write("\n".join(out)+"\n.options klu\n.control\nrun\nset filetype=binary\nwrite /tmp/act.raw all\nquit\n.endc\n.end\n")
    r=subprocess.run([NG,"-b",p],capture_output=True,text=True)
    try:n,a=raw("/tmp/act.raw")
    except Exception as e:print(f,"failed",r.stderr[-300:]);continue
    ix={}
    for i,x in enumerate(n):
        x=x.lower();x=x[2:-1] if x.startswith("v(") else x;ix[x]=i
    dev=flat(out[1:]);miss=sum(any(t!="0" and t not in ix for t in d) for d in dev)
    a=np.c_[a,np.zeros(len(a))];I=np.array([[ix.get(t,a.shape[1]-1) for t in d] for d in dev])
    mv=np.abs(np.diff(a,axis=0))[:,I].max(2)
    print(f"{f}: {len(dev)} transistors ({miss} with unknown nodes), {len(a)} points; awake share:",*[f"{d:.0e}:{(mv>d).mean():.3f}" for d in(1e-12,1e-9,1e-7,1e-6,1e-5,1e-4,1e-3)],flush=True)
