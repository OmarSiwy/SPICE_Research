#!/usr/bin/env python3
"""Innermost loops of the symbols that match a pattern, from the disassembly:
loops.py <binary> <regex> [dump]. Per loop: floating-point arithmetic
instructions by width (scalar, 128, 256, 512), divides, gathers, branches that
are not the back edge, and the packed share of operations (lanes counted)."""
import re,subprocess,sys
FP=re.compile(r'^v?(add|sub|mul|div|sqrt|max|min|fn?m(?:add|sub)\d+|rcp14|rndscale)(p|s)(d|s)$')
def lanes(m,ops):
    if m[1]=='s': return 1,'s'
    w=512 if 'zmm' in ops else 256 if 'ymm' in ops else 128
    return w//(64 if m[2]=='d' else 32),w
def functions(b,pat):
    for l in subprocess.run(['nm','-S','--defined-only',b],capture_output=True,text=True).stdout.splitlines():
        w=l.split(None,3)
        if len(w)==4 and re.search(pat,w[3]): yield w[3],int(w[0],16),int(w[1],16)
def disassemble(b,a,s):
    out=subprocess.run(['objdump','-d','-M','intel','--no-show-raw-insn',f'--start-address={a}',f'--stop-address={a+s}',b],capture_output=True,text=True).stdout
    ins=[]
    for l in out.splitlines():
        m=re.match(r'\s*([0-9a-f]+):\s+(\S+)\s*(.*)',l)
        if m: ins.append((int(m[1],16),m[2],m[3]))
    return ins
def loops(ins):
    at={a:i for i,(a,_,_) in enumerate(ins)}
    edges=[]
    for i,(a,m,o) in enumerate(ins):
        if m.startswith('j'):
            t=re.match(r'([0-9a-f]+)',o)
            if t and int(t[1],16) in at and at[int(t[1],16)]<=i: edges.append((at[int(t[1],16)],i))
    heads={}
    for h,e in edges: heads[h]=max(e,heads.get(h,0))
    spans=sorted(heads.items())
    return [(h,e) for h,e in spans if not any((h2>h or e2<e) and h2>=h and e2<=e for h2,e2 in spans)]
def census(ins,h,e):
    c={'s':0,128:0,256:0,512:0}; ops=0; pk=0; div=gat=br=call=0
    for a,m,o in ins[h:e+1]:
        if m=='call': call+=1
        if m.startswith('v') and ('gather' in m or 'scatter' in m): gat+=1
        if m.startswith('j') and not (m=='jmp'):
            t=re.match(r'([0-9a-f]+)',o); br+= 0 if t and int(t[1],16)==ins[h][0] else 1
        f=FP.match(m.replace('{','')) 
        if f:
            f3=re.match(r'^v?(?:\D+?|\D+\d+)(p|s)(d|s)$',m); n,w=lanes((None,f[2],f[3]),o); c[w]+=1; ops+=n; pk+=n if w!='s' else 0
            div+= m.startswith('vdiv') or m.startswith('div')
    return c,ops,pk,div,gat,br,call
if __name__=='__main__':
    b,pat=sys.argv[1:3]; dump=len(sys.argv)>3
    for n,a,s in functions(b,pat):
        ins=disassemble(b,a,s); print('##',n[:150],s)
        for h,e in loops(ins):
            c,ops,pk,div,gat,br,call=census(ins,h,e)
            if ops==0 and not dump: continue
            print(f"  {ins[h][0]:x}-{ins[e][0]:x} insns {e-h+1:3d} fp s{c['s']} x{c[128]} y{c[256]} z{c[512]} div {div} gather {gat} branches {br} calls {call} packed {100*pk//max(ops,1)}%")
            if dump and ops: print('\n'.join(f"      {x:x}: {m} {o}" for x,m,o in ins[h:e+1]))
