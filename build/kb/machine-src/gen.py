"""Builds ideas-machine.tsv and coverage-machine.tsv from the ' ¦ ' source files."""
import re,sys,glob,os
K='/home/claude/work/cc-kb/docs/research/'; S=os.path.dirname(os.path.abspath(__file__))
def slug(h):
    h=h.strip().lower(); h=re.sub(r'[`*]','',h); h=re.sub(r'\[([^\]]*)\]\([^)]*\)',r'\1',h)
    return re.sub(r'[^\w\- ]','',h).replace(' ','-')
sec={}; cur=None
for l in open(K+'../DECISIONS.md'):
    if l.startswith('## '): cur=slug(l[3:])
    m=re.match(r'\*\*([A-Z]+-?[A-Z]*\d*)\. ',l)
    if m: sec[m[1]]=cur
    m=re.match(r'\*\*Brief (6\.\d+)',l)
    if m: sec['Brief '+m[1]]=cur
sec['Brief 6.2']='brief-section-6-default-by-default'
AL={'r1':'sources/lead/RESEARCH-challengers.md','r2':'sources/lead/RESEARCH-challengers-v2.md','brief':'sources/lead/circuit-core-build-prompt.md','plan':'sources/lead/PLAN.md','fid':'sources/lead/FIDELITY.md','a3':'sources/r3/audit/AUDIT.md','a4':'sources/r4/audit/AUDIT.md','oracle':'sources/r4/oracle/REPORT.md','oracleD':'sources/r4/oracle/DELTA.md','refs':'sources/r4/references/REPORT.md','refsD':'sources/r4/references/DELTA.md','vs':'../../research/vs-ngspice/REPORT.md','vst':'../../research/vs-ngspice/logs/tables.md','mc':'../../research/multicore/REPORT.md','r5':'sources/r5/check/REPORT.md'}
for n in 'ARCHITECTURE BENCH DECISIONS OUTPUT PROVENANCE REPORT REQUESTS RESEARCH REVIEW TESTING'.split(): AL[n]='../'+n+'.md'
AL['mb']='sources/r5/modal-batch/REPORT.md'; AL['esRE']='sources/espice/README.md'
for n in '02-baseline 03-rspice 06-open-issues 15-design-sweeps'.split(): AL['es'+n[:2]]='sources/espice/'+n+'.md'
HD={}
def heads(p):
    if p not in HD:
        H=[];seen={};fence=False
        for l in open(K+p):
            if l.startswith('```'): fence=not fence
            m=re.match(r'#+ (.*)',l)
            if m and not fence:
                a=slug(m[1]);n=seen.get(a,0);seen[a]=n+1
                H.append((re.sub(r'[`*]','',m[1]).strip(),a+(f'-{n}' if n else '')))
        HD[p]=H
    return HD[p]
def ref(m):
    a,_,h=m[1].partition('|'); p=AL[a]; label=os.path.basename(p)[:-3] if a not in('r1','r2','a3','a4','oracle','refs','vs','mc','r5','brief','plan','fid','mb','esRE','oracleD','refsD','vst') else {'r1':'round 1','r2':'round 2','a3':'r3 audit','a4':'r4 audit','oracle':'r4 oracle','oracleD':'r4 oracle delta','refs':'r4 references','refsD':'r4 references delta','vs':'vs-ngspice','vst':'vs-ngspice tables','mc':'multicore','r5':'r5 check','mb':'r5 modal batch','esRE':'ESpice index','brief':'build brief','plan':'PLAN','fid':'FIDELITY'}[a]
    if not h: return f'[{label}]({p})'
    for t,s in heads(p):
        if t.startswith(h): return f'[{label}, {h.rstrip(" .:")}]({p}#{s})'
    print('no heading',a,h); BAD.append(h); return m[0]
BAD=[]
def link(t):
    t=re.sub(r'\{([A-Za-z0-9]+(?:\|[^}]*)?)\}',lambda m: ref(m) if m[1].partition('|')[0] in AL else m[0],t)
    def d(m):
        i=m[1].replace('_',' ')
        if i.startswith('ST') and i not in sec: a='operating-point-starts-and-sweeps-round-5-plan-step-3'
        elif i in('SO5','SO6') and i not in sec: a='the-linear-solver-plan-step-4'
        else: a=sec[i]
        return f'[DECISIONS {i}](../DECISIONS.md#{a})'
    t=re.sub(r'D:([A-Za-z0-9._-]+)',d,t)
    return t
def rows(pat,n):
    out=[]
    for f in sorted(glob.glob(S+'/'+pat)):
        for i,l in enumerate(open(f),1):
            l=l.rstrip('\n')
            if not l or l.startswith('#'): continue
            c=[x.strip() for x in l.split('¦')]
            if len(c)!=n: print(f,i,len(c),l[:90]); sys.exit(1)
            out.append([link(x) for x in c])
    return out
ST={'built','building','planned','hook','pinned only','closed: measured','closed: argued','never tested','owner ruled out'}
r=rows('ideas-*.txt',10); seen={}
for x in r:
    if x[3] not in ST: print('bad status',x[0],x[3]); sys.exit(1)
    if x[0] in seen: print('dup',x[0]); sys.exit(1)
    seen[x[0]]=1

VF={'12f':('12f-time-loop-and-skipping-decisions',"Verdicts: the builders' choices in the time loop and in skipping work"),'12g':('12g-solve-assembly-and-torn-decisions',"Verdicts: the builders' choices in solves, assembly and tearing"),'12a':('12a-tests-bench-and-foundation','Verdicts: tests, bench and foundation'),'12b':('12b-planner-and-scheduler','Verdicts: planner, scheduler and pool'),'12c':('12c-newton-start-and-sweep-decisions',"Verdicts: the builders' choices in Newton, starts and sweeps"),'12d':('12d-ordering-and-factor-decisions',"Verdicts: the builders' choices in ordering and factoring"),'12e':('12e-analysis-decisions',"Verdicts: the builders' choices in the analyses"),'12i':('12i-device-decisions',"Verdicts: the builders' choices in devices and models"),'13':('13-against-ngspice','Verdicts: the comparison with ngspice'),'14':('14-references-and-patents','Verdicts: patents, owner rules and references')}
V={}
for f in sorted(glob.glob(S+'/verdicts-*.txt')):
    cur=None
    for l in open(f):
        l=l.rstrip('\n')
        if l.startswith('## '):
            c=[x.strip() for x in l[3:].split('¦')]
            assert len(c)==3,l
            if c[0] in V: print('dup verdict',c[0]); sys.exit(1)
            cur=V[c[0]]={'v':c[1],'f':c[2]}
        elif l and l[0] in 'WRALN' and l[1]==':': cur[l[0]]=link(l[2:].strip())
        elif l and l[0]!='#': print('?',f,l[:80]); sys.exit(1)
for k in V:
    if k not in seen: print('verdict without row',k); sys.exit(1)
    if V[k]['v'].split(':')[0].split()[0] not in('TAKEN','DISCARDED','OPEN'): print('verdict?',k); sys.exit(1)
miss=[x[0] for x in r if x[0] not in V]
body={f:[] for f in VF}
def deep(t): return re.sub(r'\]\((?!https?:|#)',r'](../',t)
for x in r:
    if x[0] not in V: continue
    v=V[x[0]]; h=f"{x[0]} {x[1]}: {v['v']}"; a=slug(h)
    p=[f'### {h}','','- **What it is.** '+(v.get('W') or x[2][0].upper()+x[2][1:].rstrip('.')+'.')]
    p.append('- **Reasoning.** '+v['R'])
    if 'A' in v: p.append('- **What it assumed.** '+v['A'])
    if 'L' in v: p.append('- **Lesson.** '+v['L'])
    n=v.get('N') or (x[7][0].upper()+x[7][1:].rstrip('.')+'.')
    p.append('- **What would improve or reopen it.** '+n)
    p.append(f'- **Evidence.** {x[4][0].upper()+x[4][1:]}. Best number: {x[6]}. {x[8]}. Code: {x[9]}.')
    body[v['f']].append((x[0],h,a,deep('\n'.join(p))))
    x[9]+=f' · [verdict](verdicts/{VF[v["f"]][0]}.md#{a})'
H='id name what status evidence factor best_number reopen_or_kill source code_or_plan'.split()
open(K+'ideas-machine.tsv','w').write('\t'.join(H)+'\n'+''.join('\t'.join(x)+'\n' for x in r))
os.makedirs(K+'verdicts',exist_ok=True)
for f,(n,t) in VF.items():
    if not body[f]: continue
    pre=''
    q=S+f'/head-{f}.md'
    if os.path.exists(q): pre=deep(link(open(q).read()))+'\n'
    c=[(k,h) for k,h,_,_ in body[f]]
    s1=lambda w:[k for k,h in c if h.split(': ')[-1 if not 're-judge' in h else -2].startswith(w)]
    out=f'# {t}\n\n{pre}'+'\n\n'.join(b for _,_,_,b in body[f])+'\n'
    open(K+f'verdicts/{n}.md','w').write(out); print(n,len(out.split()),len(body[f]))
c=rows('cov-*.txt',3)
open(K+'coverage-machine.tsv','w').write('source\tsection\twhere\n'+''.join('\t'.join(x)+'\n' for x in c))
T=['# Verdicts: every other recorded decision, in one table','','docs/DECISIONS.md holds about 270 entries. Those with a cost, an open end or a lesson have their own verdict in 12a to 12g, 12i, 13 and 14. The rest are here, each with its verdict and whether its reason still holds. "Holds" means that nothing in rounds 1 to 5 or on `main` at 12c8d9b contradicts it.','','| Decisions | What was decided | Verdict | Reason, and does it hold |','|---|---|---|---|']
for l in open(S+'/other-12h.txt'):
    c=[x.strip() for x in l.rstrip('\n').split('¦')]
    if len(c)!=4: print('12h?',l[:60]); sys.exit(1)
    T.append('| '+' | '.join(c).replace('||','')+' |')
T+=['','**Reasons that have fallen away** (the builder was right on the day): F5 and A2 (sibling threads), F6 (4,096 of a cheap item), M7 and ML2 (unsorted vector batches), SS5 (cold lanes without vectors), C3 (no model read `gmin`), G8 (a build budget), D22 (one core has no lines to move), K15 (one block a session), RM6 (64 outputs as a stand-in for "dear"), A1\'s refusal to fold the product (several workers on small circuits), B4\'s ceiling (our own rate). Each has its verdict: search the id in [the ledger](../ideas-machine.tsv).','']
open(K+'verdicts/12h-other-recorded-decisions.md','w').write('\n'.join(T)+'\n'); print('12h',len(' '.join(T).split()))
for f in sorted(glob.glob(S+'/topic-*.md')):
    n=os.path.basename(f)[6:]; t=link(open(f).read()); open(K+n,'w').write(t); print(n,len(re.sub(r'\]\([^)]*\)',']',t).split()))
from collections import Counter
print(len(r),Counter(x[3] for x in r),len(c)); print('no verdict yet:',*miss)
if BAD: sys.exit(1)
