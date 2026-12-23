"""16-core estimate against stock ngspice at 16 threads: the plan of fidelity/amdahl.py on the 32-core host's 1-worker
regions (research/multicore run-2), then the counts of this topic on top. Prints ms and ratio."""
import json,sys,re
sys.path.insert(0,"/home/claude/work/r5/timeloop/exp"); from split import load,C
src=open("/home/claude/work/fidelity/amdahl.py").read().split("print(")[0]; A={}; exec(src,A); plan_src=A["plan"]
import inspect
def terms(case,r,vera):
    """plan()'s per-region times: call it with one region at a time."""
    return {k:plan_src(case,{**{j:0.0 for j in r},k:r[k]},vera) for k in r}
NEED=["evaluate","assemble","factor","solve","converge","symbolic","step_control","commit_snapshot","output","schedule","stamp_linear","plan","other"]
EV={"tran_chain_100":(17040,589,100,1.64),"tran_chain_1k":(17940,589,1000,1.64),"tran_chain_10k":(26940,589,10000,1.64),"tran_post_200":(5483,476,200,1.93),"tran_post_2k":(7283,476,2000,1.93)}
UNIT={}
def regions(c):
    d=load(c); p=d["probe"]["1"]; r={k:p["regions"].get(k,[0,0,0])[2]/1e6 for k in NEED if k!="other"}; run=p["run_s"]*1e3
    r["other"]=max(0,run-sum(r.values())); s=d["core"]["1"]["build_run_s"]["median"]*1e3/run
    return {k:v*s for k,v in r.items()},d["ngspice_omp"]["16"]["analysis_s"]["median"]*1e3,p["regions"]["evaluate"][1]
print("| Case | ngspice 16t, ms | target (3x) | plan with W11: ms (ratio) | + replay, torn or memo start: ms (ratio) | + state settled for evaluated devices only | + pipelining: ms (ratio) |\n|---|---|---|---|---|---|---|")
for c in C:
    out=[]
    for vera in (False,True):
        r,ng,items=regions(c); t=terms(c,r,vera); base=sum(t.values()); w=0.45 if vera else 1.0; n=dict(t); pipe=None; settle=None; plain=None
        if c in EV:
            ev,it,N,pr=EV[c]; unit=r["evaluate"]/(822*N if "chain" in c else 709*N)  # ms an evaluation, transient, one worker
            opw=terms(c,r,vera)["evaluate"]*0  # P4's start is in the evaluate region already: priced below
            grow=4.0
            n["evaluate"]=ev*unit*w/grow + it*N*(3.2e-6 if N<=2000 else 17.4e-6)/(1 if N<=1000 else 8) + (30+N/10)*unit*w
            n["converge"]=t["converge"]
            plain=sum(n.values()); m=dict(n); m["other"]=t["other"]*min(1,3*ev/231/N)  # state settled for the evaluated devices only (3x: chunk rounding)
            settle=sum(m.values()); n=m
            work=("evaluate","assemble","factor","solve","converge")
            pipe=sum(v for k,v in n.items() if k not in work)+sum(n[k] for k in work)/(0.8*pr) if True else None
        elif c.startswith("op_chain"):
            N={"100":100,"1k":1000,"10k":10000}[c[9:]]; u=r["evaluate"]/(10*N)*0.62
            n["evaluate"]=(30*u+3*N*u/(10 if N==100 else 14))*w
        elif c=="op_mesh_1k":
            u=r["evaluate"]/items; f=3/26
            n["evaluate"]=(24*5*2*u+3*1152*u/14)*w
            for k in ("assemble","factor","solve","converge"): n[k]=t[k]*f
        elif c.startswith("dc_"):
            pts,ev,it=(1024,6616+1208+300,2141) if c.endswith("1024") else (64,1452+1208+300,226)
            u=r["evaluate"]/(9.05*100*pts)
            n["evaluate"]=((1208+300)*u+(ev-1508)*u/8)*w + it*100*2.3e-6/8
            g=it/(9.1*pts)
            for k in ("assemble","solve","factor","converge"): n[k]=r[k]*g/8
        out.append((base,plain or sum(n.values()),pipe,ng,n,t,settle))
    b=out[1]; a=out[0]
    fmt=lambda v,ng: "–" if v is None else f"{v:.2f} ({ng/v:.1f})" if v<100 else f"{v:.0f} ({ng/v:.1f})"
    print(f"| `{c}` | {b[3]:.4g} | {b[3]/3:.3g} | {fmt(b[0],b[3])} | {fmt(b[1],b[3])}; without W11 {fmt(a[1],a[3])} | {fmt(b[6],b[3])} | {fmt(b[2],b[3])} |")
    if "-v" in sys.argv: print("   ",{k:round(v,2) for k,v in b[4].items() if v>0.01*b[1]})
