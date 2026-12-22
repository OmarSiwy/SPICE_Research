# Critical path by discrete events: every lane has an owner (one core, or p/m cores); the sweep walks from owner to owner.
# phased: all lanes evaluated and factored, two barriers, then the sweep. walking: a lane's next evaluation starts as soon as its own update is known.
import math,re,sys
from model import B,EV,TEST,ASM,LTE,costs,info,cost
LINE=.010; FLAG=.25     # us a cache line moved between cores (written and read), us a flag (modal-batch: 3-7 ns read, up to 25 write; 180-260 ns one way)
def load(c,w):
    R=[tuple(map(int,l.split())) for l in open(f"log/{c}.{w}")]; t=open(f"log/{c}.{w}.txt").read(); g=lambda k:int(re.search(k+r" (\d+)",t)[1]); info[c]=dict(N=g("dev"),pairs=g("pairs"),nz=g("lunz"),nnz=g("nnzA"),unk=g("unk")); return R,g("acc")
def lane(c,e,q,b,extra=0): # evaluate, assemble, factor one lane on q cores
    N=info[c]["N"]; t=N*(TEST+ASM+extra)/q+math.ceil(math.ceil(e/8)/q)*EV
    if q>1: t+=2*B[q]+info[c]["nnz"]/8*LINE*(q-1)/q+info[c]["unk"]/8*LINE
    return t+b[0]
P2=(1,2,4,8,16,32)
def base(D,c,P,mode=""):
    R,acc=D; b=costs(c,mode); N=info[c]["N"]; return min((sum(lane(c,r[1],q,b)+b[2]+b[5] for r in R)+acc*N*LTE/q,q) for q in P2 if q<=P)
def win(D,c,P,mode="",walk=True):
    R,acc=D; b=costs(c,mode); S=b[2]+b[4]+b[5]; hand=FLAG+info[c]["unk"]/4*LINE; best=None
    for p in [x for x in P2 if x<=P]:
        core=[0.]*p; own={}; first=0; T=0; prevS=0.; known={}; nextid=0
        for r in R:
            m,E,_,ret,rej=r[:5]; ev=r[5:]; q=1
            while q*2*m<=p: q*=2
            G=p//q; tE=[0]*m; base_t=max(core) if not walk else 0
            who=[]
            for k in range(m):
                i=first+k; g=i%G if G>=m else i%G; ready=known.get(i,prevS) if walk else (prevS+(B[p] if p>1 else 0)); s=max(core[g],ready); d=lane(c,ev[k],q,b,LTE); tE[k]=s+d; core[g]=tE[k]; who.append(g)
            if not walk: 
                j=max(tE)+(B[p] if p>1 else 0); core=[j]*p; tE=[j]*m
            t=prevS if walk else 0; t0=known.get("last",0) if walk else 0; t=0
            for k in range(m):
                i=first+k; s=max(t+(hand if k and G>1 else 0),tE[k],core[who[k]] if walk else 0); t=s+S; core[who[k]]=max(core[who[k]],t); known[i]=t+(0 if walk else 0)
            prevS=t+.2; first+=ret; T=prevS
        if best is None or T<best[0]: best=(T,p)
    return best
if __name__=="__main__":
    Ws=(2,4,6,8,12,16,24,32) if "10k" not in " ".join(sys.argv) else (4,8,16,32); mode=sys.argv[1] if len(sys.argv)>1 and sys.argv[1]!="-" else ""
    cs=sys.argv[2:] or "ring_100 logic_100 sram_100 sampler_100 logic_100_t50 tran_chain_100 tran_post_200 ring_1k logic_1k sram_1k sampler_1k tran_chain_1k logic_1k_rc ring_1k_rc ring_1k_t50 logic_1k_t50 sram_1k_t50 sampler_1k_t50".split()
    print("linear costs:", "measured" if cost else "counted, not measured", mode, "| ms of the loop at the plan (cores used) | phased window | walking sweep")
    for c in cs:
        D={w:load(c,w) for w in (1,)+Ws}; s=f"{c:15s}"
        for P in (1,4,8,16):
            b=base(D[1],c,P,mode); a=min(win(D[k],c,P,mode,False)+(k,) for k in Ws); w=min(win(D[k],c,P,mode,True)+(k,) for k in Ws)
            s+=f" | {P:2d}c {b[0]/1e3:6.2f} ({b[1]:2d}); W{a[2]:<2d} x{b[0]/a[0]:.2f}; W{w[2]:<2d} x{b[0]/w[0]:.2f}"
        print(s,flush=True)
