"""BSIM4 as a DAG: values, derivatives (forward, reverse, Markowitz elimination), counts, C emission, check."""
import math, sys, collections
from dag import G, V, Reader, load_cards

U=['d','g','s','b','di','si','gi','gm','bi','sbulk','dbulk','flowZ28sZ2csiZ29','flowZ28dZ2cdiZ29','flowZ28gZ2cgmZ29','flowZ28giZ2cgmZ29','flowZ28bZ2csbulkZ29','flowZ28bZ2cbiZ29','flowZ28bZ2cdbulkZ29']

class AD:
    """Derivatives of nodes by the three branch voltages (0: vds, 1: vgs, 2: vbs)."""
    def __init__(s,g,nl): s.g=g; s.m={}; s.nl=nl
    def partials(s,n):
        """[(arg, local partial node)] of node n."""
        g=s.g; op=g.op[n]; a=g.args[n]
        if g.uni[n] or op in('v','x','inst','alpha','strip','lt','le','eq','and','not'): return []
        one=g.c(1.0)
        if op=='add': return [(a[0],one),(a[1],one)]
        if op=='sub': return [(a[0],one),(a[1],g.c(-1.0))]
        if op=='neg': return [(a[0],g.c(-1.0))]
        if op=='mul': return [(a[0],a[1]),(a[1],a[0])] 
        if op=='div':
            r=g.rcp(a[1]); return [(a[0],r),(a[1],g.neg(g.mul(n,r)))]
        if op=='rcp': return [(a[0],g.neg(g.mul(n,n)))]
        if op=='exp': return [(a[0],n)]
        if op=='log': return [(a[0],g.rcp(a[0]))]
        if op=='sqrt': return [(a[0],g.mul(g.rcp(n),g.c(0.5)))]
        if op=='sel': return [(a[1],g.selz(a[0],one)),(a[2],g.selz(g.not_(a[0]),one))]
        if op=='selz': return [(a[1],g.selz(a[0],one))]
        raise KeyError(op)
    def d(s,n,l):
        """Forward: d n / d leaf l as a node."""
        k=(n,l)
        if k in s.m: return s.m[k]
        g=s.g; op=g.op[n]; a=g.args[n]; z=g.c(0.0)
        if op=='v': r=g.c(1.0 if a[0]==l else 0.0)
        elif g.uni[n] or op in('strip','inst','alpha','lt','le','eq','and','not'): r=z
        elif op=='sel': r=g.sel(a[0],s.d(a[1],l),s.d(a[2],l))
        elif op=='selz': r=g.selz(a[0],s.d(a[1],l))
        elif op=='div':
            r=g.mul(g.sub(s.d(a[0],l),g.mul(n,s.d(a[1],l))),g.rcp(a[1]))
        else:
            r=z
            for (j,p) in s.partials(n): 
                dj=s.d(j,l)
                if g.isc(dj) and g.cv(dj)==0: continue
                r=g.add(r,g.mul(dj,p))
        s.m[k]=r; return r

CFG={'core':'gen/core.txt','U':U,'refs':None}
def build(card,mode='card',simplify=2,basis=3,share=True,cfg=CFG):
    g=G(mode,simplify,share)
    leaf=[g.mk('v',i) for i in range(4)]
    rootleaf={0:0,1:1,3:2}   # d,g,b relative to s; root 2 is the reference
    ad=AD(g,basis)
    # x nodes carry the unknown's root; only differences are taken
    class XN: pass
    xs={}
    for i,u in enumerate(cfg['U']):
        xs[u]=g.mk('x',card['full'][i]) if card['full'][i]<4 else g.c(0.0)
    sub0=g.sub
    def sub(a,b):
        if g.op[a]=='x' and g.op[b]=='x':
            ra,rb=g.args[a][0],g.args[b][0]
            if ra==rb: return g.c(0)
            if rb==2: return leaf[rootleaf[ra]]
            if ra==2: return g.neg(leaf[rootleaf[rb]])
            return sub0(leaf[rootleaf[ra]],leaf[rootleaf[rb]])
        return sub0(a,b)
    g.sub=sub
    def ddx(g_,n,u):
        r=card['full'][u]
        if r==2:
            t=g.c(0)
            for l in range(3): t=g.add(t,ad.d(n,l))
            return g.neg(t)
        return ad.d(n,rootleaf[r])
    card=dict(card); card['x']=xs; card['ddx']=ddx
    card['strip']=lambda g_,n: n if g.uni[n] else g.mk('strip',n)
    card['inst']=lambda g_,f: g.c(1.0 if f=='mfactor' else 0.0)
    rd=Reader(g,card)
    lines=open(cfg['core']).read().split('\n')
    i=next(k for k,l in enumerate(lines) if l.strip()=='} {')
    m=rd.run(lines[i+1:]+['}'])
    f=lambda k: rd.con(m[f'f{k}']).n
    def su(*t):
        r=g.c(0)
        for s,k in t: r=g.add(r,f(k)) if s>0 else g.sub(r,f(k))
        return r
    if cfg.get('stamps'):
        F,Qs=cfg['stamps']; rows=[0,1,3]
        def tot(st,root): return su(*[(s_,k) for (u,s_,k) in st if card['full'][cfg['U'].index(u)]==root])
        return g,ad,[tot(F,r_) for r_ in rows],[tot(Qs,r_) for r_ in rows],rd
    I=[su((1,0),(1,4),(1,5),(1,27)), su((-1,2),(-1,4),(1,8)), su((-1,5),(-1,6),(-1,8),(-1,25),(-1,27))]
    Q=[su((1,1),(-1,28)), su((1,3)), su((1,7),(1,26),(1,28))]
    return g,ad,I,Q,rd

def topo(g,outs):
    seen=set(); order=[]
    st=[(o,0) for o in reversed(outs)]
    while st:
        n,p=st.pop()
        if p: order.append(n); continue
        if n in seen: continue
        seen.add(n); st.append((n,1))
        if g.uni[n]: continue
        for a in reversed(g.args[n]):
            if isinstance(a,int) and not isinstance(a,bool) and g.op[n] not in('v','x','inst','alpha') and a not in seen: st.append((a,0))
    return order

CAT={'add':'addsub','sub':'addsub','mul':'mul','div':'div','rcp':'div','neg':'neg','sqrt':'sqrt','exp':'exp','log':'log','sel':'sel','selz':'sel','lt':'cmp','le':'cmp','eq':'cmp','and':'logic','not':'logic','strip':None,'v':None,'x':None,'const':None,'K':None,'inst':None,'alpha':None}
def counts(g,outs):
    c=collections.Counter(); order=topo(g,outs)
    use=collections.Counter()
    for n in order:
        if g.uni[n] or g.op[n]=='v': continue
        for a in g.args[n]:
            if isinstance(a,int): use[a]+=1
    for n in order:
        if g.uni[n]: continue
        k=CAT[g.op[n]]
        if k: c[k]+=1
    fma=0; taken=set()
    for n in order:
        if not g.uni[n] and g.op[n] in('add','sub'):
            for a in g.args[n]:
                if g.op[a]=='mul' and not g.uni[a] and use[a]==1 and a not in taken: taken.add(a); fma+=1; break
    c['fma_pairs']=fma
    c['arith_uops']=c['addsub']+c['mul']-fma+c['neg']
    c['total']=sum(v for k,v in c.items() if k not in('fma_pairs','arith_uops'))-fma
    return c

def reverse(g,ad,outs):
    """Reverse mode: the 3 partials of each output, sharing local partials."""
    res=[]
    for o in outs:
        order=[n for n in topo(g,[o]) if not g.uni[n]]
        adj=collections.defaultdict(lambda: g.c(0)); adj[o]=g.c(1.0)
        for n in reversed(order):
            w=adj[n]
            if g.isc(w) and g.cv(w)==0: continue
            for j,p in ad.partials(n):
                if g.uni[j]: continue
                adj[j]=g.add(adj[j],g.mul(p,w))
        res.append([adj[g.memo[('v',l)]] for l in range(3)])
    return res

def markowitz(g,ad,outs,nl=3):
    """Vertex elimination on the linearised graph in greedy Markowitz order."""
    order=[n for n in topo(g,outs) if not g.uni[n]]
    pred={n:{} for n in order}; succ={n:{} for n in order}
    for n in order:
        for j,p in ad.partials(n):
            if g.uni[j] or j not in pred: continue
            q=pred[n].get(j); p=p if q is None else g.add(q,p)
            pred[n][j]=p; succ[j][n]=p
    # outputs that also feed others get their own sink
    sinks=[]
    for k,o in enumerate(outs):
        s=('out',k); pred[s]={o:g.c(1.0)}; succ[s]={}; 
        if o in succ: succ[o][s]=g.c(1.0)
        else: pred[s]={}
        sinks.append(s)
    import heapq
    pos={n:i for i,n in enumerate(order)}
    def cost(n):
        # multiplications by a non-trivial weight
        a=sum(1 for w in pred[n].values()); b=sum(1 for w in succ[n].values()); return a*b-0.3*(a+b)
    alive={n for n in order if g.op[n]!='v'}
    heap=[(cost(n),pos[n],n) for n in alive]; heapq.heapify(heap)
    while heap:
        c,_,n=heapq.heappop(heap)
        if n not in alive: continue
        c2=cost(n)
        if c2>c+1e-9: heapq.heappush(heap,(c2,pos[n],n)); continue
        alive.discard(n)
        P=pred.pop(n); S=succ.pop(n)
        for j in P: del succ[j][n]
        for k in S: del pred[k][n]
        for j,wj in P.items():
            for k,wk in S.items():
                w=g.mul(wj,wk); q=pred[k].get(j)
                w=w if q is None else g.add(q,w)
                pred[k][j]=w; succ[j][k]=w
        for x in list(P)+list(S):
            if x in alive: heapq.heappush(heap,(cost(x),pos[x],x))
    return [[pred[s].get(g.memo[('v',l)],g.c(0)) for l in range(nl)] for s in sinks]

def forward(g,ad,outs): return [[ad.d(o,l) for l in range(3)] for o in outs]

def evaluate(g,outs,vds,vgs,vbs):
    """Scalar evaluation in python (the check's oracle path)."""
    v={}
    for n in topo(g,outs):
        op=g.op[n]; a=g.args[n]
        if g.uni[n]: v[n]=g.val[n]; continue
        if op=='v': v[n]=(vds,vgs,vbs)[a[0]]; continue
        if op=='alpha': v[n]=1e12; continue
        try:
            x=v[a[0]]
            if op=='add': r=x+v[a[1]]
            elif op=='sub': r=x-v[a[1]]
            elif op=='mul': r=x*v[a[1]]
            elif op=='div': r=x/v[a[1]]
            elif op=='rcp': r=1/x
            elif op=='neg': r=-x
            elif op=='strip': r=x
            elif op=='exp': r=math.exp(x) if x==x and x<709 else (math.inf if x==x else x)
            elif op=='log': r=math.log(x) if x>0 else math.nan
            elif op=='sqrt': r=math.sqrt(x) if x>=0 else math.nan
            elif op=='lt': r=x<v[a[1]]
            elif op=='le': r=x<=v[a[1]]
            elif op=='eq': r=x==v[a[1]]
            elif op=='and': r=x and v[a[1]]
            elif op=='not': r=not x
            elif op=='sel': r=v[a[1]] if x else v[a[2]]
            elif op=='selz': r=v[a[1]] if x else 0.0
            else: raise KeyError(op)
        except ZeroDivisionError: r=math.nan if op=='rcp' and x!=x else math.inf
        except OverflowError: r=math.inf
        v[n]=r
    return [v[o] for o in outs]

def check(g,card,I,Q,G_,C_,pts,verbose=True):
    outs=I+Q+[x for r in G_ for x in r]+[x for r in C_ for x in r]
    worst=[0.0]*4; bad=None
    for (t,ref) in pts:
        o=evaluate(g,outs,t[0]-t[2],t[1]-t[2],t[3]-t[2])
        f=ref[0:4]; G=ref[4:20]; q=ref[20:24]; C=ref[24:40]
        rows=[0,1,3]; cols=[0,1,3]
        fs=max(map(abs,f))+1e-15; qs=max(map(abs,q))+1e-20; gs=max(map(abs,G))+1e-15; cs=max(map(abs,C))+1e-20
        e=[max(abs(o[i]-f[rows[i]]) for i in range(3))/fs, max(abs(o[3+i]-q[rows[i]]) for i in range(3))/qs,
           max(abs(o[6+3*i+j]-G[4*rows[i]+cols[j]]) for i in range(3) for j in range(3))/gs,
           max(abs(o[15+3*i+j]-C[4*rows[i]+cols[j]]) for i in range(3) for j in range(3))/cs]
        for k in range(4):
            if not e[k]<=worst[k]:
                worst[k]=e[k]
    return worst

if __name__=='__main__':
    cards=load_cards('out/ref.txt')
    for tag in('n','p'):
        c=cards[tag]
        for mode,S in(('shape',0),('shape',1),('shape',2),('card',2)):
            g,ad,I,Q,rd=build(c,mode,S)
            G_=forward(g,ad,I); C_=forward(g,ad,Q)
            fl=[x for r in G_+C_ for x in r]
            print(tag,mode,S,'values',dict(counts(g,I+Q)))
            print(tag,mode,S,'forward',dict(counts(g,I+Q+fl)))
            if mode=='shape':
                hoist=[n for n in topo_u(g,I+Q+fl)] if False else 0
            print('  check chain',check(g,c,I,Q,G_,C_,c['pts'][:200]),' dc',check(g,c,I,Q,G_,C_,c['pts'][2048:2248]))
            if S==2 and mode=='card':
                R=reverse(g,ad,I+Q); print(tag,'reverse',dict(counts(g,I+Q+[x for r in R for x in r])))
                M=markowitz(g,ad,I+Q); print(tag,'markowitz',dict(counts(g,I+Q+[x for r in M for x in r])))
                print('  check markowitz',check(g,c,I,Q,M[:3],M[3:],c['pts'][:200]), check(g,c,I,Q,M[:3],M[3:],c['pts'][2048:2248]))
