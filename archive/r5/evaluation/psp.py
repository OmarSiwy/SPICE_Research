"""PSP103 through the same reader: counts, checks, kernels."""
from emit2 import *
import re
def config(src,core):
    t=open(src).read()
    U=re.findall(r'^\s+(\w+), //',t[t.index('pub const U = enum'):t.index('pub const num_ports')],re.M)
    r=t[t.index('inline fn zResidual('):]; r=r[:r.index('return res;')]
    F=[]
    for b in re.split(r'\n    \{\n',r)[1:]:
        c=re.search(r'const c = m\.(f\d+);',b).group(1)
        if '.val() != 0.0' in b:
            m=re.search(r'const flow = S\.sel\(m\.(f\d+), m\.(f\d+)',b)
            # a collapsible branch: its flow cancels when both ends share a root, else it is refused below
            src_=('flow',m.group(1),m.group(2)) if m else None
            continue
        for u,op in re.findall(r'res\[@intFromEnum\(U\.(\w+)\)\] = zRow\(S, \.\w+, res\[[^\]]*\]\.(add|sub)\(c\)\)',b): F.append((u,1 if op=='add' else -1,int(c[1:])))
    q=t[t.index('pub fn evalQ('):]; sites=[int(x) for x in re.findall(r'm\.f(\d+)',q[:q.index('\n}')].split('.q = ')[-1])]
    Q=[(u,1 if s=='1.0' else -1,sites[int(k)]) for k,u,s in re.findall(r'\.\{ \.site = (\d+), \.row = \.(\w+), \.sign = (-?1\.0) \}',t[t.index('pub const q_stamps'):t.index('pub const q_lte')])]
    return {'core':core,'U':U,'stamps':(F,Q)}
if __name__=='__main__':
    cfg=config('/home/claude/work/vera-gen/psp103.zig','gen/core_psp.txt')
    cards=load_cards('out/ref_psp.txt'); c=cards['n']
    for mode,S in(('shape',1),('card',2)):
        g,ad,I,Q,rd=build(c,mode,S,cfg=cfg)
        print(mode,S,'values',dict(counts(g,I+Q)))
        Gf,Cf=forward(g,ad,I),forward(g,ad,Q)
        print(mode,S,'forward',dict(counts(g,I+Q+[x for r in Gf+Cf for x in r])))
        print('  check chain',check(g,c,I,Q,Gf,Cf,c['pts'][:200]),'dc',check(g,c,I,Q,Gf,Cf,c['pts'][2048:2248]))
    M=markowitz(g,ad,I+Q); print('markowitz',dict(counts(g,I+Q+[x for r in M for x in r])))
    print('  check',check(g,c,I,Q,M[:3],M[3:],c['pts'][:200]))
