# Modelled time of the transient loop per case and core count: plan items 1A, 1B, 1C (W=1) against the same with a window.
# Inputs: per-round logs (lanes, evaluations, worst lane, retired), linear costs from out/bench.log (measured here) or counted fallback.
import re,os,sys,math
B={1:0,2:.18,4:.46,8:.65,16:.92,32:1.3}            # us a barrier, EPYC 9654 (modal-batch)
EV=8*.0805                                          # us a block of eight evaluations, EPYC (K1)
TEST,ASM,LTE=.010,.005,.003                         # us a device: replay test, assembly of 24 columns, step passes and bounds
cost={}
if os.path.exists("out/bench.log"):
    for l in open("out/bench.log"):
        m=re.match(r"(\S+) us: factor ([\d.]+)\s+eight at once ([\d.]+)\s+solve ([\d.]+)\s+eight at once ([\d.]+)\s+carry ([\d.]+)\s+test ([\d.]+)",l)
        if m: v=[float(x) for x in m.groups()[1:]]; cost[m[1]]=[min(a,b) for a,b in zip(v,cost.get(m[1],v))]
info={}
def load(c,w):
    R=[tuple(map(int,l.split())) for l in open(f"log/{c}.{w}")]; t=open(f"log/{c}.{w}.txt").read(); info[c]=dict(N=int(re.search(r"dev (\d+)",t)[1]),pairs=int(re.search(r"pairs (\d+)",t)[1]),nz=int(re.search(r"lunz (\d+)",t)[1]),nnz=int(re.search(r"nnzA (\d+)",t)[1])); return R,int(re.search(r"acc (\d+)",t)[1])
def costs(c,mode):
    i=info[c]; b=cost.get(c.replace("_t50","")) 
    if b is None: # counted: 0.35 ns a pair, 1.2 ns an entry of L+U
        tf=.35e-3*i["pairs"]+1.2e-3*i["nz"]; ts=1.0e-3*i["nz"]; tc=.5e-3*i["nnz"]; b=[tf,3*tf,ts,2*ts,tc,.1*ts]
    b=list(b)
    if mode=="fastlu": b=[x*.5 for x in b[:4]]+b[4:]   # a lane or tile kernel twice as fast as the scalar tape, for both sides
    return b
def evalt(E,p,eff):
    if E==0: return 0
    blk=math.ceil(E/8); t=math.ceil(blk/p)*EV
    return t if not eff or p==1 else t+min(1.2,.3*math.log2(p))+blk*EV/p*(1.0 if blk>40 else .2)*(math.log2(p)/4)   # the kernel batch's measured shortfall (100: 2.06, 200: 2.24, 1000: 12.1 us at 16)
def base(R,steps,c,P,eff=False,mode=""):
    N=info[c]["N"]; tf,t8,ts,ts8,tc,tt=costs(c,mode); best=None
    for p in [q for q in (1,2,4,8,16) if q<=P]:
        T=sum(evalt(E,p,eff)+N*(TEST+ASM)/p+2*B[p]+tf+ts+tt for m,E,x,r,j in R)+steps*N*LTE/p
        if best is None or T<best[0]: best=(T,p)
    return best
def window(R,steps,c,P,eff=False,mode="",pipe=False):
    N=info[c]["N"]; tf,t8,ts,ts8,tc,tt=costs(c,mode); best=None
    for p in [q for q in (1,2,4,8,16) if q<=P]:
        T=0
        for m,E,x,r,j in R:
            g=math.ceil(m/8); fac=min(math.ceil(m/p)*tf, math.ceil(g/p)*t8)
            par=evalt(E,p,eff)+m*N*(TEST+ASM+LTE)/p+fac; sweep=m*(ts+tc+tt)
            if pipe and p>1: T+=max(sweep+.3*m, par*p/(p-1), par/ max(1,m) + 0) + .5     # the sweep overlaps the next round's parallel phase; .3 us a hand-off
            else: T+=par+2*B[p]+sweep
        if best is None or T<best[0]: best=(T,p)
    return best
if __name__=="__main__":
    cs=sys.argv[1:] or "ring_100 logic_100 sram_100 sampler_100 tran_chain_100 tran_post_200 ring_1k logic_1k sram_1k sampler_1k tran_chain_1k logic_1k_rc ring_1k_rc logic_1k_t50 sram_1k_t50 sampler_1k_t50".split()
    Ws=(2,4,6,8,12,16,24,32)
    for eff,mode in ((False,""),(True,""),(False,"fastlu")):
        print(f"\n== evaluation {'at the measured efficiency' if eff else 'ideal + barrier'}; {mode or 'scalar LU'}; ms loop time, W=1 (cores used) -> best window (W, cores): ratio")
        for c in cs:
            D={w:load(c,w) for w in (1,)+Ws}; s=f"{c:15s}"
            for P in (1,4,8,16):
                b=base(*D[1],c,P,eff,mode); w=min((window(*D[k],c,P,eff,mode)+(k,) for k in Ws)); q=min((window(*D[k],c,P,eff,mode,True)+(k,) for k in Ws)); s+=f" | {P:2d}: {b[0]/1e3:6.2f}({b[1]}) {w[0]/1e3:6.2f}(W{w[2]},{w[1]}) x{b[0]/w[0]:.2f}, pipe x{b[0]/q[0]:.2f}"
            print(s)
