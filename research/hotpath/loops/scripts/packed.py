# packed.py <binary> <callgrind.out with --dump-instr=yes>: per function, executed FP operations by width.
import sys,re,subprocess,collections
binary,cg=sys.argv[1:3]; top=int(sys.argv[3]) if len(sys.argv)>3 else 22
FP=re.compile(r'^v?(fn?m(add|sub)\w*|(add|sub|mul|div|sqrt|min|max|rndscale|round|scalef|reduce|getexp|getmant)|range|fixupimm)?(p|s)(d|s)$')
op_of={}
cur=None
p=subprocess.Popen(['objdump','-d','--no-show-raw-insn','-w',binary],stdout=subprocess.PIPE,text=True)
kind={}
for l in p.stdout:
    if '\t' not in l: continue
    a,b=l.split('\t',1); a=a.strip()
    if not a.endswith(':'): continue
    m=b.split(None,1); op=m[0]; args=m[1] if len(m)>1 else ''
    k=re.match(r'^v?(fn?m(?:add|sub)(?:132|213|231)|add|sub|mul|div|sqrt|min|max)(p|s)(d|s)$',op)
    ad=int(a[:-1],16)
    if k:
        fma=k[1].startswith('f'); w=1
        if k[2]=='p': w=8 if 'zmm' in args else 4 if 'ymm' in args else 2
        kind[ad]=('fp',w,2 if fma else 1,k[1])
    elif op.startswith(('vgather','vscatter')): kind[ad]=('gs',0,0,op)
    elif op.startswith('v') and re.match(r'v(perm|unpck|shuf|insert|extract|broadcast|blend)',op): kind[ad]=('sh',0,0,op)
    elif op=='call': kind[ad]=('call',0,0,op)
    elif op.startswith('j') and op!='jmp': kind[ad]=('jcc',0,0,op)
names={}
fn=collections.defaultdict(lambda:collections.Counter())
cur=None; last=0; skip=False
rel=re.compile(r'^(0x[0-9a-f]+|\+\d+|-\d+|\*)\s+(\S+)\s+(\d+)')
for l in open(cg):
    if l.startswith('fn='):
        m=re.match(r'fn=\((\d+)\)(?: (.*))?',l); 
        if m[2]: names[m[1]]=m[2].strip()
        cur=names.get(m[1],m[1])
    elif l.startswith('cfn='):
        m=re.match(r'cfn=\((\d+)\)(?: (.*))?',l)
        if m[2]: names[m[1]]=m[2].strip()
    elif l.startswith('calls='): skip=True
    else:
        m=rel.match(l)
        if not m: continue
        t=m[1]
        ad=last if t=='*' else int(t,16) if t.startswith('0x') else last+(int(t[1:],0) if t[0]=='+' else -int(t[1:],0))
        last=ad
        if skip: skip=False; continue
        n=int(m[3]); c=fn[cur]; c['ir']+=n
        k=kind.get(ad)
        if not k: continue
        if k[0]=='fp': c['w%d'%k[1]]+=n; c['flops']+=n*k[1]*k[2]; c['divsqrt']+=n*(k[3] in('div','sqrt')); c['pf']+=n*k[1]*k[2]*(k[1]>1)
        else: c[k[0]]+=n
print(f"{'Ir M':>8} {'Mflop':>8} {'packed%':>7} {'w1 M':>7} {'w2 M':>7} {'w4 M':>7} {'w8 M':>7} {'div M':>6} {'gs M':>6} {'shuf M':>7} {'jcc M':>6} {'call M':>6} function")
T=sum((c for c in fn.values()),collections.Counter())
def row(c,n): print(f"{c['ir']/1e6:8.2f} {c['flops']/1e6:8.2f} {100*c['pf']/(c['flops'] or 1):7.1f} {c['w1']/1e6:7.2f} {c['w2']/1e6:7.2f} {c['w4']/1e6:7.2f} {c['w8']/1e6:7.2f} {c['divsqrt']/1e6:6.2f} {c['gs']/1e6:6.2f} {c['sh']/1e6:7.2f} {c['jcc']/1e6:6.2f} {c['call']/1e6:6.2f} {n}")
row(T,'TOTAL')
for n,c in sorted(fn.items(),key=lambda x:-x[1]['ir'])[:top]: row(c,n[:90])
