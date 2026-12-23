"""Any collapse: one derivative leaf per surviving node but the source, one row per surviving node but the source."""
from psp import *
def config2(src,core):
    cfg=config(src,core); t=open(src).read(); r=t[t.index('inline fn zResidual('):]; r=r[:r.index('return res;')]
    fl=[]
    for b in re.split(r'\n    \{\n',r)[1:]:
        if '.val() != 0.0' not in b: continue
        m=re.search(r'const flow = S\.sel\(m\.(f\d+), m\.(f\d+)',b)
        if not m: continue
        ends=re.findall(r'res\[@intFromEnum\(U\.(\w+)\)\] = zRow\(S, \.\w+, res\[[^\]]*\]\.(add|sub)\(flow\)\)',b)
        fl.append((int(m.group(1)[1:]),int(m.group(2)[1:]),ends))
    cfg['flows']=fl; return cfg
def buildg(card,mode,S,cfg,ref=2,shape=None):
    old=dag.G.K
    if shape is not None:
        def K(g,k,v):
            if k in shape: return g.c(v)
            i=g.mk('K',k); g.val[i]=v; return i
        dag.G.K=K
    g=G(mode,S,True); ad=AD(g,3); U=cfg['U']; root=[card['root'][i] for i in range(len(U))]
    live=sorted({root[i] for i in range(len(U)) if not U[i].startswith('flow')}-{ref}); leaf={r:g.mk('v',i) for i,r in enumerate(live)}
    xs={u:g.mk('x',root[i]) for i,u in enumerate(U)}
    sub0=g.sub
    def sub(a,b):
        if g.op[a]=='x' and g.op[b]=='x':
            ra,rb=g.args[a][0],g.args[b][0]
            if ra==rb: return g.c(0)
            if rb==ref: return leaf[ra]
            if ra==ref: return g.neg(leaf[rb])
            return sub0(leaf[ra],leaf[rb])
        return sub0(a,b)
    g.sub=sub
    def ddx(g_,n,u):
        r=root[u]
        if r==ref:
            t=g.c(0)
            for l in range(len(live)): t=g.add(t,ad.d(n,l))
            return g.neg(t)
        return ad.d(n,live.index(r))
    c=dict(card); c['x']=xs; c['ddx']=ddx; c['strip']=lambda g_,n: n if g.uni[n] else g.mk('strip',n); c['inst']=lambda g_,f: g.c(1.0 if f=='mfactor' else 0.0)
    rd=Reader(g,c); lines=open(cfg['core']).read().split('\n'); i=next(k for k,l in enumerate(lines) if l.strip()=='} {')
    m=rd.run(lines[i+1:]+['}']); f=lambda k: rd.con(m[f'f{k}']).n
    F,Qs=list(cfg['stamps'][0]),cfg['stamps'][1]
    for cond,val,ends in cfg['flows']:
        if g.val[f(cond)]!=0: F+=[(u,1 if op=='add' else -1,val) for u,op in ends]
    def tot(st,r):
        t=g.c(0)
        for u,s,k in st:
            if root[U.index(u)]==r: t=g.add(t,f(k)) if s>0 else g.sub(t,f(k))
        return t
    dag.G.K=old
    return g,ad,[tot(F,r) for r in live],[tot(Qs,r) for r in live],live
if __name__=='__main__':
    cfg=config2('/home/claude/work/vera-gen/bsim4va.zig','gen/core.txt')
    c={'r':{},'i':{},'b':{},'root':{},'full':{},'pts':[]}
    for l in open('out/ref_ptm.txt'):
        p=l.split()
        if p[0]=='r': c['r'][int(p[1])]=math.nan if 'nan' in p[2] else float.fromhex(p[2])
        elif p[0] in'ib': c[p[0]][int(p[1])]=int(p[2])
        elif p[0]=='gmin': c['gmin']=float.fromhex(p[1])
        elif p[0]=='root': c['root'][int(p[1])]=int(p[2]); c['full'][int(p[1])]=int(p[3])
        elif p[0]=='pt': c['pts'].append(([float.fromhex(v) for v in p[1:12]],[float.fromhex(v) for v in p[13:]]))
    out=['#include "vmath.h"']
    print('0 or +-1 among the setup reals:',sum(v in(0,1,-1) for v in c['r'].values()))
    for mode,S in(('shape',1),('card',2)):
        g,ad,I,Q,live=buildg(c,mode,S,cfg); n=len(live)
        M=markowitz(g,ad,I+Q,n)
        J=[x for r in M for x in r]; nz=[x for x in J if not(g.isc(x) and g.cv(x)==0)]
        F=[ad.d(o,l) for o in I+Q for l in range(n)]
        print(mode,S,'rows',live,'values',dict(counts(g,I+Q)),'\n  forward',dict(counts(g,I+Q+F)),'\n  markowitz',dict(counts(g,I+Q+J)),'nonzero partials',len(nz),'of',len(J))
    worst=[0]*4
    outs=I+Q+J
    for x,ref in c['pts']:
        # leaves are voltages against the source
        def ev(): 
            vals=[x[r]-x[2] for r in live]; return vals
        vals=ev(); o=evaluate_n(g,outs,vals) if 'evaluate_n' in globals() else None
        if o is None: break
    s,k=emit(g,I+Q+nz,'ptm_all'); out.append(s); s,k=emit(g,I+Q,'ptm_val'); out.append(s)
    open('gen/kptm.c','w').write('\n'.join(out))
    # check with a leaf vector of any length
    import model as mm
    src=open('model.py').read(); src=src[src.index('def evaluate('):src.index('def check(')].replace('def evaluate(g,outs,vds,vgs,vbs)','def evaluate_n(g,outs,leafs)').replace('(vds,vgs,vbs)[a[0]]','leafs[a[0]]'); exec(src)
    for x,ref in c['pts'][::4]:
        o=evaluate_n(g,outs,[x[r]-x[2] for r in live]); 
        rows=[ [u for u in range(11) if c['root'][u]==r] for r in live]
        f=[sum(ref[u] for u in rw) for rw in rows]+[sum(ref[11+u] for u in rw) for rw in rows]
        # one lane per unknown in the reference: add the columns of merged unknowns
        Jr=[sum(ref[22+11*(h*11+u)+v] for u in rows[i] for v in rows[k]) for h in(0,1) for i in range(n) for k in range(n)]
        a=[o[:n],o[n:2*n],o[2*n:2*n+n*n],o[2*n+n*n:]]; b=[f[:n],f[n:],Jr[:n*n],Jr[n*n:]]
        for q in range(4):
            sc=max(map(abs,b[q]))+1e-20; e=max(abs(p-z) for p,z in zip(a[q],b[q]))/sc; worst[q]=e if not e<=worst[q] else worst[q]
    print('worst relative error, values and partials',[f'{w:.1e}' for w in worst])
    with open('gen/pointsptm.h','w') as f:
        f.write(f'#define NL {n}\n#define NO {2*n+len(nz)}\nstatic const double pin[{n}][512]={{'+','.join('{'+','.join((x[r]-x[2]).hex() for x,_ in c['pts'][:512])+'}' for r in live)+'};\n')
