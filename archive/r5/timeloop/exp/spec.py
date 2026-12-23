"""Forward pipelining, bitwise or discard: while iterate j (j>=2) of step n verifies x_{j-1}, the first evaluation of
step n+1 is computed at the extrapolation of x_{j-1}, on the step size guessed by rule. It is bitwise what the serial loop
computes iff iterate j converges (ngspice publishes x_{j-1}) and the guess of h was right."""
import collections
E="/home/claude/work/r5/timeloop/exp/out/"
for c in ["tran_chain_100","tran_chain_1k","tran_chain_10k","tran_post_200","tran_post_2k"]:
    L=open(E+c+".it").read().split("\n"); S=collections.OrderedDict()
    for a in L[0::2]:
        f=a.split()
        if f and f[1]=="1": S.setdefault(int(f[0]),[]).append(f)
    st=list(S.values()); n=len(st); it=sum(len(s) for s in st)
    k=[len(s) for s in st]; h=[float(s[0][5]) for s in st]; t=[float(s[0][4]) for s in st]
    # guess: the grid rule with LTE not binding: h_next=min(2h,10ps), clipped at the next breakpoint (known in advance)
    bps=[0.1e-9,0.15e-9,0.6e-9,0.65e-9,1.1e-9,1.15e-9,1.6e-9,1.65e-9,2e-9]
    ok=0; save=0
    hit_h=0
    for i in range(n-1):
        nb=min([b for b in bps if b>t[i]+1e-16] or [2e-9]); g=min(2*h[i],1e-11)
        at_bp=any(abs(t[i]-b)<1e-16 for b in bps)
        if at_bp:
            nb2=nb; sd=1e-11; g=min(h[i],0.1*min(sd,nb2-t[i]))
        if t[i]+g>nb: g=nb-t[i]
        good=abs(g-h[i+1])<1e-6*h[i+1]; hit_h+=good
    r=it-n   # rounds when every step's first evaluation rides on the previous step's last
    rr=sum(k)-hit_h
    print(f"{c}: steps {n}, iterations {it}; next step size known before the LTE test {hit_h}/{n-1}; evaluation rounds {it} -> {rr} ({it/rr:.2f}x); speculations discarded {sum(x-2 for x in k)} of {sum(x-1 for x in k)}")
