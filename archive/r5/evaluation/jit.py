"""What a small run-time code generator would produce: one pass of instruction selection over the DAG and a
linear scan with furthest-next-use eviction, no optimising compiler. Emits AVX-512 assembly for gcc's assembler."""
from emit2 import *
import time, bisect
CT={}   # numeric constants of the math sequences: name -> index, broadcast from memory
def const(x):
    x=float(x); return ('c',CT.setdefault(x,len(CT)))
def lower(g,outs):
    """A list of [op, dst, srcs]; operands ('v',id) registers, ('m',id) masks, ('k',i) per-lane constants, ('c',i) broadcast."""
    order=topo(g,outs); use=collections.Counter()
    for n in order:
        if g.uni[n] or g.op[n]=='v': continue
        for a in g.args[n]:
            if isinstance(a,int): use[a]+=1
    for o in outs: use[o]+=1
    K={}; L=[]; nv=[0]; loc={}
    def new(c='v'): nv[0]+=1; return (c,nv[0])
    def r(a):
        if g.uni[a]:
            v=g.val[a]
            return ('k',K.setdefault(a,len(K)))
        return loc[a]
    def I(op,*s,c='v'):
        d=new(c); L.append((op,d,s)); return d
    fused={}; taken=set()
    for n in order:
        if g.op[n] in('add','sub') and not g.uni[n]:
            a,b=g.args[n]
            for p,q,s in((a,b,0),(b,a,1)):
                if g.op[p]=='mul' and not g.uni[p] and use[p]==1: fused[n]=(p,q,s); taken.add(p); break
    def vexp(x):
        x=I('min',I('max',x,const(-745.0)),const(709.7)); sh=const(6755399441055744.0)
        t=I('fma',x,const(16*1.4426950408889634),sh); k=I('sub',t,sh)
        q=I('fnma',k,const(float.fromhex('0x1.62e42fefa39efp-1')/16),x); q=I('fnma',k,const(float.fromhex('0x1.abc9e3b39803fp-56')/16),q)
        q2=I('mul',q,q); p=I('fma',const(1/5040),q,const(1/720)); w=I('fma',const(1/120),q,const(1/24)); p=I('fma',p,q2,w)
        w=I('fma',const(1/6),q,const(0.5)); p=I('fma',p,q2,w); p=I('fma',p,q2,q); T=I('tab16_e',t); y=I('fma',T,p,T)
        return I('scalef',y,I('mul',k,const(1/16)))
    def vlog(x):
        m=I('getmant',x); e=I('getexp',I('mul',x,const(float.fromhex('0x1.5555555555555p0')))); j=I('add',m,const(2.0**48))
        rc,lv,lw=I('tab16_r',j),I('tab16_v',j),I('tab16_w',j); one=const(1.0)
        q=I('fms',m,rc,one); q2=I('mul',q,q); q4=I('mul',q2,q2)
        a=I('fma',const(-1/4),q,const(1/3)); b=I('fma',const(-1/6),q,const(1/5)); c=I('fma',const(-1/8),q,const(1/7)); d=I('fma',const(-1/10),q,const(1/9))
        t=I('fma',I('fma',d,q2,c),q4,I('fma',b,q2,a)); t=I('fma',t,q,const(-0.5))
        hi=I('fma',e,const(float.fromhex('0x1.62e42fefa3800p-1')),lv); lo=I('fma',e,const(float.fromhex('0x1.ef35793c76730p-45')),lw)
        s=I('add',hi,q); er=I('add',I('sub',hi,s),q); return I('add',s,I('fma',t,q2,I('add',er,lo)))
    for n in order:
        if g.uni[n] or n in taken: continue
        op=g.op[n]; a=g.args[n]
        if op=='v': loc[n]=I('load',('in',a[0])); continue
        if op in('lt','le','eq'): loc[n]=I('cmp'+op,r(a[0]),r(a[1]),c='m'); continue
        if op=='and': loc[n]=I('kand',loc[a[0]],loc[a[1]],c='m'); continue
        if op=='not': loc[n]=I('knot',loc[a[0]],c='m'); continue
        if n in fused:
            p,q,s=fused[n]; x,y=g.args[p]; loc[n]=I('fma' if op=='add' else ('fms' if s==0 else 'fnma'),r(x),r(y),r(q))
        elif op in('add','sub','mul','div'): loc[n]=I(op,r(a[0]),r(a[1]))
        elif op=='rcp': loc[n]=I('div',const(1.0),r(a[0]))
        elif op=='neg': loc[n]=I('xor',r(a[0]),const(-0.0))
        elif op=='strip': loc[n]=loc[a[0]]
        elif op=='sqrt': loc[n]=I('sqrt',r(a[0]))
        elif op=='exp': loc[n]=vexp(r(a[0]))
        elif op=='log': loc[n]=vlog(r(a[0]))
        elif op=='sel': loc[n]=I('blend',r(a[1]),r(a[2]),loc[a[0]])
        elif op=='selz': loc[n]=I('selz',r(a[1]),loc[a[0]])
    st=[('store',None,(r(o) if not g.uni[o] else r(o),('out',k))) for k,o in enumerate(outs)]
    # stores right after the value is made shorten its life
    made={}
    for i,(o,d,s) in enumerate(L):
        if d: made[d]=i
    at=collections.defaultdict(list)
    for s in st:
        if s[2][0][0]=='v': at[made[s[2][0]]].append(s)
        else: L.append(s)
    out=[]
    for i,x in enumerate(L): out.append(x); out+=at.get(i,[])
    return out,K
def allocate(L,name,K):
    """Linear scan, 32 zmm and 7 mask registers, eviction of the value used furthest away."""
    t0=time.perf_counter()
    uses=collections.defaultdict(list)
    for i,(o,d,s) in enumerate(L):
        for x in s:
            if x[0] in'vm': uses[x].append(i)
    asm=[]; reg={}; free={'v':list(range(31,-1,-1)),'m':list(range(7,0,-1))}; held={'v':{},'m':{}}; slot={}; nslot=[0]; ptr=collections.Counter(); spills=reloads=0
    def nxt(x):
        u=uses[x]; return u[ptr[x]] if ptr[x]<len(u) else 1<<30
    def mem(x):
        return f'{slot[x]*64}(%rsp)'
    def take(c,busy):
        nonlocal spills
        if free[c]: return free[c].pop()
        x=max((y for y in held[c] if y not in busy),key=nxt); R=held[c].pop(x); del reg[x]
        if x not in slot:
            slot[x]=nslot[0]; nslot[0]+=1; spills+=1
            asm.append(f'vmovapd %zmm{R},{mem(x)}' if c=='v' else f'kmovb %k{R},{mem(x)}')
        return R
    def bring(x,busy):
        nonlocal reloads
        if x in reg: return reg[x]
        R=take(x[0],busy); reg[x]=R; held[x[0]][x]=R; reloads+=1
        asm.append(f'vmovapd {mem(x)},%zmm{R}' if x[0]=='v' else f'kmovb {mem(x)},%k{R}'); return R
    def src(x):   # as a last operand, possibly memory
        if x[0]=='k': return f'{x[1]*64}(%rdi)'
        if x[0]=='c': return f'jit_C+{x[1]*8}(%rip){{1to8}}'
        if x in reg: return f'%zmm{reg[x]}'
        return mem(x)
    for i,(o,d,s) in enumerate(L):
        busy=set(x for x in s if x[0] in'vm')
        def die():
            for x in set(y for y in s if y[0] in'vm'):
                while ptr[x]<len(uses[x]) and uses[x][ptr[x]]<=i: ptr[x]+=1
                if nxt(x)==1<<30 and x in reg: R=reg.pop(x); held[x[0]].pop(x); free[x[0]].append(R)
        if o=='store':
            x=s[0]; k=s[1][1]
            if x[0]!='v': R=take('v',busy); asm.append(f'vmovupd {src(x)},%zmm{R}'); free['v'].append(R)
            else: R=bring(x,busy)
            asm.append(f'movq {8*k}(%rdx),%rax'); asm.append(f'vmovupd %zmm{R},(%rax,%rcx,8)'); die(); continue
        if o=='load': R=take('v',busy); asm.append(f'movq {8*s[0][1]}(%rsi),%rax'); asm.append(f'vmovupd (%rax,%rcx,8),%zmm{R}'); reg[d]=R; held['v'][d]=R; continue
        def inreg(x):
            if x[0] in'vm': return bring(x,busy),False
            R=take('v',busy); asm.append(f'vbroadcastsd jit_C+{x[1]*8}(%rip),%zmm{R}' if x[0]=='c' else f'vmovapd {src(x)},%zmm{R}'); return R,True
        c=d[0]
        if o in('fma','fms','fnma'):
            a,b,z=s; N={'fma':'vfmadd','fms':'vfmsub','fnma':'vfnmadd'}[o]
            last=lambda x: x[0]=='v' and uses[x][-1]<=i and x in reg
            # pick the overwritten operand: one that dies here, else a copy
            if last(z) and z not in(a,b): v='231'; dst,p,q=z,a,b
            elif last(a) and a not in(b,z): v='213' if False else '132'; dst,p,q=a,z,b     # dst=dst*q3+p2
            elif last(b) and b not in(a,z): v='132'; dst,p,q=b,z,a
            else: v=None
            if v is None:
                # copy the addend, unless it is a constant and a product operand is better loaded
                R=take('v',busy); asm.append(f'vbroadcastsd jit_C+{z[1]*8}(%rip),%zmm{R}' if z[0]=='c' else f'vmovapd {src(z)},%zmm{R}')
                if a[0]!='v' : a,b=b,a
                ra,ta=inreg(a); asm.append(f'{N}231pd {src(b)},%zmm{ra},%zmm{R}')
                if ta: free['v'].append(ra)
            else:
                R=reg.pop(dst); held['v'].pop(dst); busy.discard(dst)
                pp,qq=p,q
                if v=='231' and pp[0]!='v': pp,qq=qq,pp
                rp,tp=inreg(pp); asm.append(f'{N}{v}pd {src(qq)},%zmm{rp},%zmm{R}')
                if tp: free['v'].append(rp)
            die(); reg[d]=R; held['v'][d]=R; continue
        if o in('add','mul','sub','div','min','max','xor','scalef'):
            a,b=s
            if a[0]!='v' and o in('add','mul'): a,b=b,a
            ra,ta=inreg(a); sb=src(b); die(); R=take('v',set())if not free['v'] else free['v'].pop()
            asm.append(f"v{dict(min='minpd',max='maxpd',xor='xorpd',scalef='scalefpd').get(o,o+'pd')} {sb},%zmm{ra},%zmm{R}")
            if ta: free['v'].append(ra)
        elif o in('sqrt','getexp','getmant'):
            sa=src(s[0]); die(); R=take('v',set()); asm.append({'sqrt':f'vsqrtpd {sa},%zmm{R}','getexp':f'vgetexppd {sa},%zmm{R}','getmant':f'vgetmantpd $11,{sa},%zmm{R}'}[o])
        elif o.startswith('tab16'):
            ra=bring(s[0],busy); R=take('v',busy); t={'e':'e_tab','r':'l_r','v':'l_v','w':'l_w'}[o[-1]]
            asm.append(f'vmovapd %zmm{ra},%zmm{R}'); T=take('v',busy|{d}); asm.append(f'vmovupd {t}(%rip),%zmm{T}'); asm.append(f'vpermi2pd {t}+64(%rip),%zmm{T},%zmm{R}'); free['v'].append(T); die()
        elif o.startswith('cmp'):
            ra,ta=inreg(s[0]); sb=src(s[1]); die(); R=take('m',set()); asm.append(f"vcmppd ${dict(cmplt=17,cmple=18,cmpeq=0)[o]},{sb},%zmm{ra},%k{R}")
            if ta: free['v'].append(ra)
        elif o=='kand': a,b=bring(s[0],busy),bring(s[1],busy); die(); R=take('m',set()); asm.append(f'kandb %k{b},%k{a},%k{R}')
        elif o=='knot': a=bring(s[0],busy); die(); R=take('m',set()); asm.append(f'knotb %k{a},%k{R}')
        elif o=='blend':
            km=bring(s[2],busy); rb,tb=inreg(s[1]); sa=src(s[0]); die(); R=take('v',set()); asm.append(f'vblendmpd {sa},%zmm{rb},%zmm{R}{{%k{km}}}')
            if tb: free['v'].append(rb)
        elif o=='selz':
            km=bring(s[1],busy); sa=src(s[0]); die(); R=take('v',set()); asm.append(f'vmovapd {sa},%zmm{R}{{%k{km}}}{{z}}' if '1to8' not in sa else f'vbroadcastsd {sa.split("{")[0]},%zmm{R}{{%k{km}}}{{z}}')
        else: raise KeyError(o)
        reg[d]=R; held[c][d]=R
        if nxt(d)==1<<30: del reg[d]; held[c].pop(d); free[c].append(R)
    fr=nslot[0]*64+64
    text=[f'.globl {name}',f'.type {name},@function',f'{name}:','pushq %rbp','movq %rsp,%rbp',f'subq ${fr},%rsp','andq $-64,%rsp']+asm+['leave','ret']
    return text,(len(asm),spills,reloads,nslot[0]),time.perf_counter()-t0
if __name__=='__main__':
    cards=load_cards('out/ref.txt'); g,ad,I,Q,rd=shaped(cards)
    M=markowitz(g,ad,I+Q); outs=I+Q+[x for r in M for x in r]
    L,K=lower(g,outs); text,stat,sec=allocate(L,'jit_ln',K)
    vn=uvals(g,cards['n'])
    dat=['.data','.balign 64','.globl jit_ln_K','jit_ln_K:']+[f'.double {float(vn[a])!r}'+f',{float(vn[a])!r}'*7 for a in K]
    dat+=['.balign 64','jit_C:']+[f'.double {c!r}' for c in CT]+['.balign 64','e_tab:']+[f'.double {2**(j/16)!r}' for j in range(16)]
    open('gen/jit.s','w').write('\n'.join(['.text']+text+dat)+'\n.section .note.GNU-stack,"",@progbits\n')
    print('primitive operations',len(L),'instructions, spills, reloads, slots',stat,'python allocation s',round(sec,3))
