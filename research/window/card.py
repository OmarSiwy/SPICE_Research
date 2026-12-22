# One circuit on a card through a window, against 16 cores. The card evaluates and assembles (round 4's stand-in kernel, best measured shape);
# 16 host cores factor; the sweep stays on the host. "free" sets the card's evaluation, assembly and bus to zero.
import math,sys
from model2 import load,base,win,costs,info,LINE,FLAG
K={"A100":([(1024,38.4),(4096,38.5),(16384,67.6),(65536,141.7),(262144,471.9),(1048576,1806)],26e3),"H100":([(1024,27),(4096,27),(16384,29.6),(65536,49.4),(262144,150),(1048576,531)],55e3)}
def ker(T,n):
    if n<=T[0][0]: return T[0][1]
    for (a,x),(b,y) in zip(T,T[1:]):
        if n<=b: return x+(y-x)*(n-a)/(b-a)
    return T[-1][1]*n/T[-1][0]
def card(D,c,name,scale=1,free=False,overlap=False):
    T,bus=K[name]; R,acc=D; b=costs(c,""); i=info[c]; N=i["N"]*scale; z=scale; S=(b[2]+b[4]+b[5])*z+FLAG+i["unk"]*z/4*LINE; t=0
    for r in R:
        m=r[0]; g=0 if free else 7.5+ker(T,m*N)+m*(i["nnz"]+3*i["unk"])*z*8/bus; f=math.ceil(m/16)*b[0]*z; s=m*S; t+=max(g+f,s) if overlap else g+f+s
    return t
for c in ("logic_1k","sram_1k","sampler_1k","ring_1k"):
    Ws=(2,4,8,16,32,48,64); D={w:load(c,w) for w in (1,)+Ws}; b=base(D[1],c,16)[0]; w=min(win(D[k],c,16)[0] for k in Ws); s=f"{c:11s} plan on 16 cores {b/1e3:.1f} ms, window on 16 cores {w/1e3:.1f};"
    for n in K:
        q=min((card(D[k],c,n),k) for k in Ws); o=min((card(D[k],c,n,overlap=True),k) for k in Ws); f=min((card(D[k],c,n,free=True,overlap=True),k) for k in Ws)
        s+=f" {n}: {q[0]/1e3:.1f} (W{q[1]}), overlapped {o[0]/1e3:.1f} (W{o[1]}), card free {f[0]/1e3:.1f} (W{f[1]});"
    print(s)
