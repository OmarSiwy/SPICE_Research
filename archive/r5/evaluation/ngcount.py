"""Executed instructions of ngspice's BSIM4load per evaluation, by class: a callgrind --dump-instr file and the binary in."""
import re,subprocess,collections,sys
f,binary,evals=sys.argv[1],sys.argv[2],float(sys.argv[3])
cost=collections.Counter(); names={}; cur=None; last=0; calls=collections.Counter(); incall=False; pos=1; fn=None; cfn=None
for l in open(f):
    l=l.rstrip('\n')
    if l.startswith('positions:'): pos=len(l.split())-1; continue
    m=re.match(r'(c?fn)=\((\d+)\)(?: (.*))?',l)
    if m:
        if m.group(3): names[m.group(2)]=m.group(3)
        if m.group(1)=='fn': fn=names[m.group(2)]
        else: cfn=names[m.group(2)]
        continue
    if l.startswith('calls='):
        n=int(l.split('=')[1].split()[0]); calls[(fn,cfn)]+=n; incall=True; continue
    m=re.match(r'^(0x[0-9a-f]+|\+\d+|-\d+|\*)((?: \S+)*)$',l)
    if m and l[0] in '0+-*':
        a=m.group(1); last=int(a,16) if a[0]=='0' else last if a=='*' else last+int(a)
        p=l.split()
        if incall: incall=False; continue
        if len(p)>pos: cost[(fn,last)]+=int(p[pos])
load=max((k[0] for k in cost),key=lambda n:sum(v for k,v in cost.items() if k[0]==n) if '1e6830' in n else 0)
tot=sum(v for k,v in cost.items() if k[0]==load); print('BSIM4load',load,tot/evals,'instructions an evaluation')
dis={}
for l in subprocess.run(['objdump','-d','--no-show-raw-insn','--start-address=0x1e6830','--stop-address=0x1f8000',binary],capture_output=True,text=True).stdout.split('\n'):
    m=re.match(r'\s*([0-9a-f]+):\s+(\S+)\s*(.*)',l)
    if m: dis[int(m.group(1),16)]=(m.group(2),m.group(3))
cl=collections.Counter(); arith=collections.Counter()
for (n,a),v in cost.items():
    if n!=load: continue
    o,args=dis.get(a,('?',''))
    if o.startswith('div'): k='div'
    elif o.startswith('sqrt'): k='sqrt'
    elif o.startswith('mul'): k='mul'
    elif o.startswith(('add','sub')) and o.endswith('sd'): k='addsub'
    elif o.startswith(('add','sub')) and o.endswith('pd'): k='addsub'
    elif o.startswith(('comi','ucomi','cmp')) and 'sd' in o: k='fp compare'
    elif o.startswith(('mov','unpck','pxor','xor','and')) and ('%xmm' in args): k='fp move: load' if re.search(r'\),%xmm|0x[0-9a-f]+\(%\w+\),%xmm',args) else 'fp move: store' if re.search(r'%xmm\d+,.*\(',args) else 'fp reg/logic'
    elif o.startswith('j'): k='branch'
    elif o.startswith('call'): k='call'
    else: k='integer and other'
    if '(' in args and k in('mul','addsub','div','sqrt') : arith['memory operand of '+k]+=v
    cl[k]+=v
for k,v in cl.most_common(): print(f'  {k:22s}{v/evals:9.1f}')
for k,v in arith.most_common(): print(f'  {k:30s}{v/evals:9.1f}')
for (a,b),n in calls.most_common(): 
    if a==load: print('  calls',b[:60],round(n/evals,2))
