import re,os,glob
from heads import heads
KB='/home/claude/work/cc-kb/docs/research/'
fs=[KB+f for f in ('01-cost-model.md','02-formulations.md','03-operating-point-and-newton.md','04-transient-and-time.md','05-other-analyses.md','lessons-solve.md','ideas-solve.tsv')]+glob.glob(KB+'verdicts/0[1-5]*.md')
C={};n=0;bad=[]
for f in fs:
    t=open(f).read()
    for m in re.finditer(r'\]\(([^)\s]+)\)',t):
        u=m[1]; n+=1
        if u.startswith('http'): continue
        p,_,a=u.partition('#'); q=os.path.normpath(os.path.join(os.path.dirname(f),p)) if p else f
        if not os.path.exists(q): bad.append((f[len(KB):],u)); continue
        if a:
            if q not in C: C[q]={s for _,_,s in heads(q)}
            if a not in C[q]: bad.append((f[len(KB):],u,'anchor'))
    if '{' in re.sub(r'`[^`]*`','',t) or '<<' in t: bad.append((f[len(KB):],'leftover macro',re.findall(r'\{[^}]*\}',re.sub(r'`[^`]*`','',t))[:3]))
print(n,'links',len(bad),'bad'); print(*bad[:20],sep='\n')
