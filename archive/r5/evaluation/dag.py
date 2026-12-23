"""Hash-consed expression DAG with folding, and a reader for VerA's generated Zig core.

In: the text of a generated `core` + `zResidual` (gen/core.txt), a prepared card
(out/ref.txt: setup reals, flags). Out: a DAG of the terminal currents and charges,
if-converted (every bias-dependent branch is a select), flags resolved per card.
"""
import math, re, sys, struct
sys.setrecursionlimit(100000)

class G:
    """The DAG. mode 'card': setup reals are numbers. mode 'shape': they are symbols K,
    except 0 and 1 (and -1), which are numbers; K-only arithmetic is hoisted to the card's set-up."""
    def __init__(g, mode='card', simplify=2, share_rcp=True):
        g.op=[]; g.args=[]; g.memo={}; g.mode=mode; g.S=simplify; g.share=share_rcp
        g.uni=[]            # bias-independent
        g.val={}            # numeric value of uniform nodes (for this card)
    def mk(g, op, *a):
        k=(op,)+a
        i=g.memo.get(k)
        if i is None:
            i=len(g.op); g.memo[k]=i; g.op.append(op); g.args.append(a)
            if op=='const': u=True; g.val[i]=a[0] if a[0]==a[0] else a[0]
            elif op=='K': u=True
            elif op in('x','v','inst','alpha'): u=False
            else: u=all(g.uni[j] for j in a if isinstance(j,int))
            g.uni.append(u)
        return i
    def c(g,v):
        v=float(v)
        if v==0: v=0.0
        return g.mk('const',v)
    def K(g,k,v):
        if g.mode=='card' or v in(0.0,1.0,-1.0): return g.c(v)
        i=g.mk('K',k); g.val[i]=v; return i
    def isc(g,i): return g.op[i]=='const'
    def cv(g,i): return g.args[i][0]
    def _uni(g,op,*a):
        """A uniform (bias-independent) result: folded in card mode, a K-program node in shape mode."""
        v=_ev(op,[g.val[i] for i in a])
        if g.mode=='card' or all(g.isc(i) for i in a): return g.c(v)
        i=g.mk(op,*a); g.val[i]=v; return i
    def allu(g,*a): return all(g.uni[i] for i in a)
    # --- arithmetic
    def neg(g,a):
        if g.uni[a]: return g._uni('neg',a)
        if g.op[a]=='neg': return g.args[a][0]
        if g.S>=2 and g.op[a]=='sub': return g.sub(g.args[a][1],g.args[a][0])
        if g.op[a]=='selz': return g.selz(g.args[a][0],g.neg(g.args[a][1]))
        if g.S>=2 and g.op[a]=='mul' and g.uni[g.args[a][1]]: return g.mul(g.args[a][0],g.neg(g.args[a][1]))
        return g.mk('neg',a)
    def add(g,a,b):
        if g.allu(a,b): return g._uni('add',a,b)
        if g.isc(a) and g.cv(a)==0: return b
        if g.isc(b) and g.cv(b)==0: return a
        if g.op[b]=='neg' and not g.uni[b]: return g.sub(a,g.args[b][0])
        if g.op[a]=='neg' and not g.uni[a]: return g.sub(b,g.args[a][0])
        if g.S>=2:
            if a==b: return g.mul(a,g.c(2.0))
            # (x + u1) + u2 -> x + (u1+u2)
            if g.uni[b] and g.op[a]=='add' and g.uni[g.args[a][1]]: return g.add(g.args[a][0],g.add(g.args[a][1],b))
            if g.uni[a]: a,b=b,a
            if g.uni[b] and g.op[a]=='sub' and g.uni[g.args[a][0]]: return g.sub(g.add(g.args[a][0],b),g.args[a][1])
        if not g.uni[b] and a>b: a,b=b,a
        return g.mk('add',a,b)
    def sub(g,a,b):
        if g.allu(a,b): return g._uni('sub',a,b)
        if a==b and g.S>=1: return g.c(0)
        if g.isc(b) and g.cv(b)==0: return a
        if g.isc(a) and g.cv(a)==0: return g.neg(b)
        if g.uni[b]: return g.add(a,g.neg(b))
        if g.op[b]=='neg' and not g.uni[b]: return g.add(a,g.args[b][0])
        if g.S>=2:
            if g.uni[a] and g.op[b]=='add' and g.uni[g.args[b][1]]: return g.sub(g.sub(a,g.args[b][1]),g.args[b][0])
            if g.uni[a] and g.op[b]=='sub' and g.uni[g.args[b][0]]: return g.add(g.args[b][1],g.sub(a,g.args[b][0]))
        return g.mk('sub',a,b)
    def mul(g,a,b):
        if g.allu(a,b): return g._uni('mul',a,b)
        if g.uni[a]: a,b=b,a
        if g.isc(b):
            v=g.cv(b)
            if v==1: return a
            if v==-1: return g.neg(a)
            if v==0 and g.S>=1: return g.c(0)
        for p,q in((a,b),(b,a)):
            if g.op[p]=='selz': return g.selz(g.args[p][0],g.mul(g.args[p][1],q))
        if g.S>=2:
            if g.uni[b] and g.op[a]=='mul' and g.uni[g.args[a][1]]: return g.mul(g.args[a][0],g.mul(g.args[a][1],b))
            if g.op[a]=='neg' and g.op[b]=='neg' and not g.uni[b]: return g.mul(g.args[a][0],g.args[b][0])
            if g.op[a]=='neg': return g.neg(g.mul(g.args[a][0],b)) if not g.uni[b] else g.mul(g.args[a][0],g.neg(b))
            if g.op[b]=='neg' and not g.uni[b]: return g.neg(g.mul(a,g.args[b][0]))
        if not g.uni[b] and a>b: a,b=b,a
        return g.mk('mul',a,b)
    def div(g,a,b):
        if g.allu(a,b): return g._uni('div',a,b)
        if g.isc(b) and g.cv(b)==1: return a
        if g.isc(a) and g.cv(a)==0 and g.S>=1: return g.c(0)
        if g.S>=2 and g.uni[b]: return g.mul(a,g._uni('div',g.c(1.0),b))
        if g.S>=2 and g.share: return g.mul(a,g.rcp(b))
        return g.mk('div',a,b)
    def rcp(g,b):
        if g.uni[b]: return g._uni('div',g.c(1.0),b)
        if g.S>=2:
            if g.op[b]=='rcp': return g.args[b][0]
            if g.op[b]=='neg': return g.neg(g.rcp(g.args[b][0]))
        return g.mk('rcp',b)
    def fn(g,op,a):
        if g.uni[a]: return g._uni(op,a)
        if g.S>=2 and op=='exp':
            if g.op[a]=='log': return g.args[a][0]
            if g.op[a]=='mul' and g.uni[g.args[a][1]] and g.op[g.args[a][0]]=='log':
                return g.pow(g.args[g.args[a][0]][0],g.args[a][1])
        return g.mk(op,a)
    def pow(g,a,k):
        if g.allu(a,k): return g._uni('pow',a,k)
        kv=g.val[k] if g.isc(k) or g.mode=='card' else None
        if g.S>=2 and kv is not None:
            if kv==1: return a
            if kv==2: return g.mul(a,a)
            if kv==0.5: return g.fn('sqrt',a)
            if kv==3: return g.mul(a,g.mul(a,a))
            if kv==-1: return g.rcp(a)
        return g.fn('exp',g.mk('mul',g.fn('log',a),k))if False else g.mk('exp',g.mk('mul',g.fn('log',a),k))
    def powv(g,a,b):
        if g.uni[b]: return g.pow(a,b)
        return g.fn('exp',g.mul(b,g.fn('log',a)))
    # --- decisions
    def cmp(g,op,a,b):
        if op=='gt': return g.cmp('lt',b,a)
        if op in('gte','ge'): return g.cmp('le',b,a)
        if op=='lte': op='le'
        if op=='neq': return g.not_(g.cmp('eq',a,b))
        if g.allu(a,b):
            x,y=g.val[a],g.val[b]
            return {'lt':x<y,'le':x<=y,'eq':x==y}[op]
        return g.mk(op,a,b)
    def not_(g,c):
        if isinstance(c,bool): return not c
        if g.op[c]=='not': return g.args[c][0]
        return g.mk('not',c)
    def and_(g,a,b):
        if a is False or b is False: return False
        if a is True: return b
        if b is True: return a
        if a==b: return a
        return g.mk('and',min(a,b),max(a,b))
    def or_(g,a,b): return g.not_(g.and_(g.not_(a),g.not_(b)))
    def selz(g,c,a):
        """c ? a : 0"""
        if c is True: return a
        if c is False: return g.c(0)
        if g.isc(a) and g.cv(a)==0: return a
        if g.op[a]=='selz' and g.args[a][0]==c: return a
        return g.mk('selz',c,a)
    def sel(g,c,a,b):
        if c is True: return a
        if c is False: return b
        if a==b: return a
        if g.op[c]=='not': return g.sel(g.args[c][0],b,a)
        if g.isc(b) and g.cv(b)==0: return g.selz(c,a)
        if g.isc(a) and g.cv(a)==0: return g.selz(g.not_(c),b)
        if g.op[a]=='sel' and g.args[a][0]==c: a=g.args[a][1]
        if g.op[b]=='sel' and g.args[b][0]==c: b=g.args[b][2]
        return g.mk('sel',c,a,b)

def _ev(op,v):
    a=v[0]; b=v[1] if len(v)>1 else None
    try:
        if op=='neg': return -a
        if op=='add': return a+b
        if op=='sub': return a-b
        if op=='mul': return a*b
        if op=='div': return a/b if b!=0 else (math.nan if a==0 or a!=a else math.copysign(math.inf,a)*math.copysign(1,b))
        if op=='exp': return math.exp(a)
        if op=='log': return math.log(a) if a>0 else math.nan
        if op=='sqrt': return math.sqrt(a) if a>=0 else math.nan
        if op=='pow': return a**b if a>=0 else math.nan
    except OverflowError: return math.inf
    raise KeyError(op)

# ---------------- reader of the generated Zig ----------------
TOK=re.compile(r'\s*(?:(\d[\d.]*(?:e[+-]?\d+)?|0x[0-9a-fA-F]+)|([A-Za-z_@][A-Za-z_0-9]*)|(\+%|-%|\*%|==|!=|<=|>=|\.\{|[-+*/()\[\]{}.,!<>&]))')
def lex(s):
    out=[];i=0
    s=s.rstrip()
    while i<len(s):
        if s[i]=='"':
            j=s.index('"',i+1); out.append(('s',s[i+1:j])); i=j+1; continue
        m=re.compile(r'\s*0x[0-9a-fA-F]+').match(s,i)
        if m: out.append(('n',float(int(m.group(0),16)),int(m.group(0),16))); i=m.end(); continue
        m=TOK.match(s,i)
        if not m:
            if s[i].isspace(): i+=1; continue
            raise SyntaxError(s[i:i+60])
        if m.group(1): t=m.group(1); out.append(('n',float(t),int(t) if t.isdigit() else None))
        elif m.group(2): out.append(('i',m.group(2)))
        else: out.append(('o',m.group(3)))
        i=m.end()
    return out

class V:  # a real value: node id
    __slots__=('n',)
    def __init__(s,n): s.n=n
class I:  # a bias-dependent integer: cond ? a : b, leaves python ints
    __slots__=('c','a','b')
    def __init__(s,c,a,b): s.c,s.a,s.b=c,a,b
def imap(f,x):
    if isinstance(x,I):
        a,b=imap(f,x.a),imap(f,x.b)
        return a if type(a)==type(b) and not isinstance(a,I) and a==b else I(x.c,a,b)
    return f(x)
class B:  # a bias-dependent bool: condition node
    __slots__=('c',)
    def __init__(s,c): s.c=c

class Reader:
    def __init__(r,g,card,reals_vary=False):
        r.g=g; r.card=card; r.env={}; r.ddx_sites=[]
        r.x=card['x']   # name -> node
    # value helpers
    def con(r,v): return v if isinstance(v,V) else V(r.g.c(v))
    def tobool(r,v):
        if isinstance(v,bool): return v
        if isinstance(v,B): return v.c if not isinstance(v.c,bool) else v.c
        if isinstance(v,I): 
            g=r.g
            a=r.tobool(v.a); b=r.tobool(v.b)
            return g.or_(g.and_(v.c,a),g.and_(g.not_(v.c),b))
        return bool(v)
    def wrapb(r,c): return c if isinstance(c,bool) else B(c)
    def asint(r,v):
        if isinstance(v,B): return I(v.c,1,0)
        if isinstance(v,bool): return int(v)
        return v
    # parser
    def parse(r,s):
        r.t=lex(s); r.p=0
        v=r.expr()
        if r.p!=len(r.t): raise SyntaxError(str(r.t[r.p:r.p+8])+' in '+s[:200])
        return v
    def pk(r,k=0): return r.t[r.p+k][1] if r.p+k<len(r.t) else None
    def eat(r,x):
        if r.pk()!=x: raise SyntaxError(f'want {x} got {r.t[r.p:r.p+6]}')
        r.p+=1
    def skip_expr(r):
        """Skips one expression without evaluating (a statically dead arm)."""
        d=0
        while r.p<len(r.t):
            k,v=r.t[r.p][:2]
            if k=='o':
                if v in('(','[','{','.{'): d+=1
                elif v in(')',']','}'):
                    if d==0: return
                    d-=1
                elif v==',' and d==0: return
            elif k=='i' and v=='else' and d==0: return
            elif k=='i' and v=='if' and d==0:
                r.p+=1; r.skip_par(); r.skip_expr(); r.eat('else'); r.skip_expr(); return
            r.p+=1
    def skip_par(r):
        r.eat('('); d=1
        while d:
            v=r.t[r.p]
            if v[0]=='o' and v[1] in('(',): d+=1
            elif v[0]=='o' and v[1]==')': d-=1
            r.p+=1
    def expr(r):
        if r.pk()=='if':
            r.p+=1; r.eat('(')
            if r.pk()=='comptime':
                r.p+=1; r.eat('zSpec'); c=False
            else: c=r.tobool(r.expr())
            r.eat(')')
            if c is True:
                a=r.expr(); r.eat('else'); r.skip_expr(); return a
            if c is False:
                r.skip_expr(); r.eat('else'); return r.expr()
            a=r.expr(); r.eat('else'); b=r.expr()
            return r.pick(c,a,b)
        return r.orx()
    def pick(r,c,a,b):
        if isinstance(c,bool): return a if c else b
        if isinstance(a,V) or isinstance(b,V): return V(r.g.sel(c,r.con(a).n,r.con(b).n))
        if isinstance(a,float) or isinstance(b,float): return V(r.g.sel(c,r.con(a).n,r.con(b).n))
        a,b=r.asint(a),r.asint(b)
        return I(c,a,b)
    def orx(r):
        a=r.andx()
        while r.pk()=='or': r.p+=1; b=r.andx(); a=r.wrapb(r.g.or_(r.tobool(a),r.tobool(b)))
        return a
    def andx(r):
        a=r.cmpx()
        while r.pk()=='and': r.p+=1; b=r.cmpx(); a=r.wrapb(r.g.and_(r.tobool(a),r.tobool(b)))
        return a
    def cmpx(r):
        a=r.addx()
        while r.t[r.p][0]=='o' and r.pk() in('==','!=','<','>','<=','>=') if r.p<len(r.t) else False:
            o=r.pk(); r.p+=1; b=r.addx()
            f={'==':lambda x,y:x==y,'!=':lambda x,y:x!=y,'<':lambda x,y:x<y,'>':lambda x,y:x>y,'<=':lambda x,y:x<=y,'>=':lambda x,y:x>=y}[o]
            a,b=r.asint(a),r.asint(b)
            assert not isinstance(a,V) and not isinstance(b,V)
            a=imap(lambda x: imap(lambda y:f(x,y),b),a)
            a=r.wrapb(r.tobool(a))
        return a
    def f64(r,op,a,b):
        if isinstance(a,V) or isinstance(b,V):
            a,b=r.con(a),r.con(b); return V(getattr(r.g,{'+':'add','-':'sub','*':'mul','/':'div'}[op])(a.n,b.n))
        if isinstance(a,int) and isinstance(b,int): return a+b if op=='+' else a-b
        return {'+':lambda:a+b,'-':lambda:a-b,'*':lambda:a*b,'/':lambda:a/b}[op]()
    def addx(r):
        a=r.mulx()
        while r.p<len(r.t) and r.t[r.p][0]=='o' and r.pk() in('+','-','+%','-%'):
            o=r.pk()[0]; r.p+=1; b=r.mulx(); a=r.f64(o,a,b)
        return a
    def mulx(r):
        a=r.unary()
        while r.p<len(r.t) and r.t[r.p][0]=='o' and r.pk() in('*','/','*%'):
            o=r.pk()[0]; r.p+=1; b=r.unary(); a=r.f64(o,a,b)
        return a
    def unary(r):
        if r.t[r.p][0]=='o' and r.pk() in('-','-%'):
            r.p+=1; a=r.unary()
            return V(r.g.neg(a.n)) if isinstance(a,V) else -a
        if r.t[r.p][0]=='o' and r.pk()=='!':
            r.p+=1; a=r.unary(); return r.wrapb(r.g.not_(r.tobool(a)))
        return r.post(r.prim())
    def args(r):
        r.eat('('); out=[]
        while r.pk()!=')':
            out.append(r.expr())
            if r.pk()==',': r.p+=1
        r.eat(')'); return out
    def post(r,a):
        g=r.g
        while r.p<len(r.t) and r.t[r.p]==('o','.') :
            m=r.pk(1); r.p+=2
            b=r.args()
            if m=='val': continue           # f64 of a value: stays the node
            if m=='addC': a=V(g.add(a.n,r.con(b[0]).n))
            elif m=='scale': a=V(g.mul(a.n,r.con(b[0]).n))
            elif m in('add','sub','mul','div'): a=V(getattr(g,m)(a.n,r.con(b[0]).n))
            elif m=='neg': a=V(g.neg(a.n))
            elif m in('exp','log','sqrt'): a=V(g.fn(m,a.n))
            elif m in('lt','le','eq'): a=r.wrapb(g.cmp(m,a.n,r.con(b[0]).n))
            else: raise KeyError(m)
        return a
    def prim(r):
        g=r.g; k=r.t[r.p]; r.p+=1
        if k[0]=='n':
            return k[2] if k[2] is not None else k[1]
        if k==('o','('):
            v=r.expr(); r.eat(')'); return v
        n=k[1]
        if n=='@as':
            r.eat('('); 
            ty=r.pk(); r.p+=1
            r.eat(','); v=r.expr(); r.eat(')'); return v if ty=='f64' else r.asint(v)
        if n=='@floatFromInt': return V(g.c(r.args()[0]))
        if n in('@truncate','@intFromBool'):
            return r.asint(r.args()[0])
        if n=='@abs':
            a=r.con(r.args()[0]); return V(g.sel(g.cmp('lt',g.c(0),a.n),a.n,g.neg(a.n)))
        if n=='S':
            r.eat('.'); m=r.pk(); r.p+=1; a=r.args()
            if m=='con': return r.con(a[0]) if not isinstance(a[0],bool) else V(g.c(a[0]))
            if m=='sel': return r.pick(r.tobool(a[0]),r.con(a[1]),r.con(a[2]))
            raise KeyError(m)
        if n=='model':
            r.eat('.'); m=r.pk(); r.p+=1
            if m=='gmin__': return V(g.K(1000,r.card['gmin']))
            if m!='su': raise KeyError(m)
            r.eat('.'); f=r.pk(); r.p+=1
            if f=='b': r.eat('.'); r.eat('isSet'); return bool(r.card['b'][int(r.args()[0])])
            r.eat('['); i=int(r.expr()); r.eat(']')
            return V(g.K(i,r.card['r'][i])) if f=='r' else int(r.card['i'][i])
        if n in('true','false'): return n=='true'
        if n=='sim': r.p+=4; return False       # sim.kind == .noise
        if n=='x':
            r.eat('['); r.eat('@intFromEnum'); r.eat('('); r.eat('U'); r.eat('.'); u=r.pk(); r.p+=1; r.eat(')'); r.eat(']')
            return V(r.x[u])
        if n[0]=='h' and r.pk()=='[':
            r.eat('['); i=int(r.expr()); r.eat(']'); return r.env[(n,i)]
        if n in('zTo',):
            r.eat('('); r.eat('S'); r.eat(','); r.expr(); r.eat(','); v=r.expr(); r.eat(')'); return v
        if n in('zPick',):
            r.eat('('); r.eat('S'); r.eat(','); c=r.tobool(r.expr()); r.eat(',')
            if c is True: a=r.expr(); r.eat(','); r.skip_expr(); r.eat(')'); return a
            if c is False: r.skip_expr(); r.eat(','); a=r.expr(); r.eat(')'); return a
            a=r.expr(); r.eat(','); b=r.expr(); r.eat(')'); return r.pick(c,r.con(a),r.con(b))
        if n=='zCmp':
            r.eat('('); r.eat('S'); r.eat(','); r.eat('.'); o=r.pk(); r.p+=1; r.eat(','); a=r.con(r.expr()); r.eat(','); b=r.con(r.expr()); r.eat(')')
            return r.wrapb(g.cmp(o,a.n,b.n))
        if n in('zSqrtD','zLnD','zAbs','zStrip','zDdx','zMulP','zAddP','zInst','zPowK','zPowL','zLu','zLw','zMax','zL'):
            r.eat('(')
            if n!='zMax': r.eat('S'); r.eat(',')
            if n=='zL': r.expr(); r.eat(')'); return None
            if n=='zInst':
                f=None
                r.p+=1; r.eat(','); f=r.t[r.p][1]; r.p+=1; r.eat(')'); return V(r.card['inst'](g,f))
            a=[]
            while r.pk()!=')':
                a.append(r.expr())
                if r.pk()==',': r.p+=1
            r.eat(')')
            if n=='zSqrtD': return V(g.fn('sqrt',a[0].n))
            if n=='zLnD': return V(g.fn('log',a[0].n))
            if n=='zAbs': return V(g.sel(g.cmp('lt',g.c(0),a[0].n),a[0].n,g.neg(a[0].n)))
            if n=='zStrip': return V(r.card['strip'](g,a[0].n))
            if n=='zDdx': return V(r.card['ddx'](g,a[0].n,int(a[1])))
            if n=='zMulP': return V(g.mul(a[0].n,a[1].n))
            if n=='zAddP': return V(g.add(a[0].n,a[1].n))
            if n in('zLu','zLw'): return r.con(a[1])
            if n=='zMax': return V(g.sel(g.cmp('lt',a[2].n,a[1].n),a[1].n,a[2].n))
            if n=='zPowL': return V(g.powv(a[1].n,a[2].n))
            if n=='zPowK': return V(g.pow(a[0].n,r.con(a[1]).n))
        if n in r.env: return r.env[n]
        raise KeyError(n)
    # statements
    def run(r,lines):
        r.L=[l.strip() for l in lines]; r.k=0
        r.block(True); return r.ret
    def loop(r,name):
        k0=r.k
        while True:
            r.k=k0; s=r.block(True)
            if s!=name: return s
    def block(r,live):
        """Runs lines to the matching '}'; returns the label it left by."""
        left=None
        while r.k<len(r.L):
            l=r.L[r.k]; r.k+=1
            if not l or l.startswith('//') or l.startswith('var ') or l.startswith('if (std.debug') or l.startswith('@setFloat') or l.startswith('std.debug'): continue
            if l=='}' or l.startswith('} else {'): 
                if l!='}': r.k-=1
                return left
            on=live and left is None
            m=re.match(r'^(?:([BL]\d+): )?(while \(true\) )?\{$',l)
            if m:
                s=r.loop(m.group(1)) if m.group(2) and on else r.block(on)
                if on and s is not None and s!=m.group(1): left=s
                continue
            m=re.match(r'^(L\d+): while \(true\) \{$',l)
            if m:
                s=r.loop(m.group(1)) if on else r.block(False)
                if on: left=s
                continue
            m=re.match(r'^(break|continue) :(\w+);$',l)
            if m:
                if on: left=m.group(2)
                continue
            m=re.match(r'^if \((.*)\) \{$',l)
            if m:
                c=r.tobool(r.parse(m.group(1))) if on else False
                if not on:
                    r.block(False)
                    if r.L[r.k].startswith('} else {'): r.k+=1; r.block(False)
                    continue
                if isinstance(c,bool):
                    s=r.block(c); 
                    if r.L[r.k].startswith('} else {'):
                        r.k+=1; s2=r.block(not c); s=s if c else s2
                    left=s; continue
                e0=dict(r.env)
                s1=r.block(True); e1=r.env; r.env=dict(e0)
                assert r.L[r.k].startswith('} else {'),r.L[r.k]
                r.k+=1; s2=r.block(True); e2=r.env
                if s1!=s2: raise RuntimeError(f'arms leave by {s1} and {s2}')
                r.env=dict(e0)
                for k in set(e1)|set(e2):
                    a,b=e1.get(k),e2.get(k)
                    if a is None or b is None: 
                        r.env[k]=a if a is not None else b; continue   # a temporary of one arm
                    r.env[k]=a if a is b else r.pick(c,a,b)
                left=s1; continue
            m=re.match(r'^const (\w+)(?:: \w+)? = (.*);$',l)
            if m:
                if on: r.env[m.group(1)]=r.parse(m.group(2))
                continue
            m=re.match(r'^(h\w+)\[(\d+)\] = (.*);$',l)
            if m:
                if on:
                    v=r.parse(m.group(3)); r.env[(m.group(1),int(m.group(2)))]=v if m.group(1)=='hi' else r.con(v)
                continue
            if l.startswith('return .{'):
                r.ret={}
                while not r.L[r.k].startswith('};'):
                    m=re.match(r'^\.(f\d+) = (.*),$',r.L[r.k]); r.ret[m.group(1)]=r.parse(m.group(2)); r.k+=1
                return 'return'
            raise SyntaxError(l[:200])

def load_cards(path):
    cards={}; cur=None
    for l in open(path):
        p=l.split()
        if p[0]=='card': cur=cards[p[1]]={'r':{},'i':{},'b':{},'root':{},'full':{},'pts':[]}
        elif p[0]=='r': cur['r'][int(p[1])]=float.fromhex(p[2]) if p[2]not in('nan','-nan') else math.nan
        elif p[0] in'ib': cur[p[0]][int(p[1])]=int(p[2])
        elif p[0]=='gmin': cur['gmin']=float.fromhex(p[1])
        elif p[0]=='root': cur['root'][int(p[1])]=int(p[2]); cur['full'][int(p[1])]=int(p[3])
        elif p[0]=='pt': cur['pts'].append(([float.fromhex(v) for v in p[1:5]],[float.fromhex(v) for v in p[6:]]))
    return cards
