import re,sys,os,glob
KB='/home/claude/work/cc-kb/docs/research/'
from heads import heads
S='sources/'
P={'tl':(S+'r5/timeloop/REPORT.md','r5 timeloop'),'sm':(S+'r5/small/REPORT.md','r5 small'),'ck':(S+'r5/check/REPORT.md','r5 check'),
'evl':(S+'r5/evaluation/REPORT.md','r5 evaluation'),'slv':(S+'r5/solver/REPORT.md','r5 solver'),'mod':(S+'r5/modal-batch/REPORT.md','r5 modal-batch'),'rt':(S+'r5/runtime/REPORT.md','r5 runtime'),
'fid':(S+'lead/FIDELITY.md','FIDELITY'),'pl':(S+'lead/PLAN.md','PLAN'),'br':(S+'lead/circuit-core-build-prompt.md','build brief'),
'c1':(S+'lead/RESEARCH-challengers.md','round 1'),'c2':(S+'lead/RESEARCH-challengers-v2.md','round 2'),'a3':(S+'lead/round3-AUDIT.md','round-3 audit'),'a4':(S+'lead/round4-AUDIT.md','round-4 audit'),
'fo':(S+'r3/formulations/REPORT.md','r3 formulations'),'fod':(S+'r3/formulations/DELTA.md','r3 formulations DELTA'),'ts':(S+'r3/timescales/REPORT.md','r3 timescales'),'tsd':(S+'r3/timescales/DELTA.md','r3 timescales DELTA'),
'pr':(S+'r3/prelayout/REPORT.md','r3 prelayout'),'prd':(S+'r3/prelayout/DELTA.md','r3 prelayout DELTA'),'li':(S+'r3/literature/REPORT.md','r3 literature'),'lid':(S+'r3/literature/DELTA.md','r3 literature DELTA'),
'dy':(S+'r4/dynamics/REPORT.md','r4 dynamics'),'dyd':(S+'r4/dynamics/DELTA.md','r4 dynamics DELTA'),'x3':(S+'r3/crossfield/REPORT.md','r3 crossfield'),'x4':(S+'r4/crossfield2/REPORT.md','r4 crossfield2'),
'cx':(S+'collection/complexity/01-cpu-and-gpu-complexity.md','collection complexity'),'cr':(S+'collection/README.md','collection README'),'ce':(S+'collection/00-shared-example.md','shared example'),'cref':(S+'collection/REFERENCES.md','collection references'),
'dec':('../DECISIONS.md','DECISIONS'),'ben':('../BENCH.md','BENCH'),'vs':('../../research/vs-ngspice/REPORT.md','vs-ngspice'),'tst':('../TESTING.md','TESTING')}
for f in glob.glob(KB+S+'collection/formulations/*.md'): P['F'+os.path.basename(f)[:2]]=(f[len(KB):],'F'+os.path.basename(f)[:2])
for f in glob.glob(KB+S+'collection/analyses/*.md'): P['A'+os.path.basename(f)[:2]]=(f[len(KB):],'A'+os.path.basename(f)[:2])
errs=[]; H={}
def anchor(key,frag):
    path=os.path.normpath(KB+P[key][0])
    if key not in H: H[key]=heads(path)
    if key=='dec':
        cur=None; code=False
        import io
        hs=iter(H[key]); 
        it=[h for h in H[key]]
        n=-1
        for l in open(path):
            if l.startswith('```'): code=not code
            if not code and re.match(r'#{1,4} ',l): n+=1; cur=it[n][2]
            if l.startswith('**'+frag+'.') or l.startswith('**'+frag+' '): return cur
        errs.append(('dec',frag)); return ''
    fl=re.sub(r'[*`]','',frag).lower()
    for t in (lambda h:h.startswith(fl),lambda h:fl in h):
        for lv,h,s in H[key]:
            if t(re.sub(r'[*`]','',h).lower()): return s
    errs.append((key,frag)); return ''
def macro(text,prefix=''):
    def one(m):
        b=m[1]; label=None
        if '|' in b: b,label=b.split('|',1)
        key,_,frag=b.partition(':')
        if key not in P: errs.append(('key',m[0])); return m[0]
        path,name=P[key]
        frag=frag.strip()
        if not label:
            sh=frag if key in('dec',) else (frag.split('.')[0]+'.' if False else frag)
            label=(name+' '+sh).strip()
        a=anchor(key,frag) if frag else ''
        full=path if not prefix else os.path.normpath(prefix+path)
        return f'[{label}]({full}'+(f'#{a}' if a else '')+')'
    return re.sub(r'\{([A-Za-z0-9]+(?::[^{}]*)?(?:\|[^{}]*)?)\}',one,text)
from heads import slug
def entries(fn):
    out=[];e=None;k=None
    for l in open(fn):
        l=l.rstrip('\n')
        if l.startswith('@ '):
            h=[x.strip() for x in l[2:].split(' | ')]
            if len(h)!=5: raise SystemExit(f'{fn}: {l}')
            e=dict(zip(('id','name','tag','status','factor'),h)); out.append(e); k=None; continue
        if e is None or not l.strip(): continue
        m=re.match(r'(idx|what|why|held|lesson|next|best|ev|src|code): ?(.*)',l)
        if m: k=m[1]; e[k]=m[2]
        else: e[k]+=' '+l.strip()
    return out
STAT={'built','building','planned','hook','pinned only','closed: measured','closed: argued','never tested','owner ruled out'}
FACT={'steps','iterations','evaluations','ns per evaluation','assembly','factor','solve','set-up','memory','none'}
def main():
    led=[];ids={}
    intro={}
    for fn in sorted(glob.glob('v*.txt')):
        name=os.path.basename(fn)[1:-4]; es=entries(fn)
        head=open(fn).read().split('@ ',1)[0].strip()
        title=head.split('\n',1)[0]; pre=head.split('\n',1)[1].strip() if '\n' in head else ''
        o=[f'# {title}\n',macro(pre,'../')+'\n']
        for e in es:
            if e['id'] in ids: errs.append(('dup',e['id']))
            ids[e['id']]=1
            if e['status'] not in STAT: errs.append(('status',e['id'],e['status']))
            for f in e['factor'].split(', '):
                if f not in FACT: errs.append(('factor',e['id'],f))
            for q in ('idx','why','held','next','ev','src'):
                if q not in e: errs.append(('missing',e['id'],q))
            h=f"{e['id']} {e['name']}: {e['tag']}"
            o.append('### '+h+'\n')
            o.append('- **What it is.** '+(e['idx'].rstrip('.')+'. '+e.get('what','')).strip())
            o.append('- **Reasoning.** '+e.get('why',''))
            o.append('- **Assumed; does it still hold?** '+e.get('held',''))
            if 'lesson' in e: o.append('- **Lesson.** '+e['lesson'])
            o.append('- **Improve or reopen.** '+e.get('next',''))
            o.append('- **Evidence.** '+e.get('ev','')+'. '+e.get('src','')+(('. Code: '+e['code']) if e.get('code') else '')+'.\n')
            v=f'verdicts/{name}.md#{slug(h)}'
            led.append([e['id'],e['name'],e['idx'],e['status'],e.get('ev',''),e['factor'],e.get('best','no number'),e.get('next',''),macro(e.get('src','')),macro(e.get('code') or 'none')+f'; [verdict]({v})'])
        body=macro('\n'.join(x if x is o[0] or x is o[1] else x for x in o),'../')
        # links in body need ../ ; pre already done
        body=re.sub(r'\n{3,}','\n\n',body)
        open(KB+f'verdicts/{name}.md','w').write(body)
        print(name,len(es),'entries',len(re.sub(r'\]\([^)]*\)',']',body).split()),'words')
    if os.path.exists('pointers.tsv'):
        for l in open('pointers.tsv'):
            if l.strip():
                c=macro(l.rstrip('\n')).split('\t')
                if len(c)!=10: errs.append(('cols',l[:60],len(c)))
                if c[0] in ids: errs.append(('dup',c[0]))
                ids[c[0]]=1; led.append(c)
    with open(KB+'ideas-solve.tsv','w') as f:
        f.write('id\tname\twhat\tstatus\tevidence\tfactor\tbest_number\treopen_or_kill\tsource\tcode_or_plan\n')
        for r in led: f.write('\t'.join(x.replace('\t',' ') for x in r)+'\n')
    loc={r[0]:re.search(r'\[verdict\]\(verdicts/([^)]*)\)',r[-1])[1] for r in led if re.search(r'\[verdict\]\(verdicts/([^)]*)\)',r[-1])}
    rx=re.compile(r'(?<![\w\[/#`-])('+'|'.join(sorted(map(re.escape,loc),key=len,reverse=True))+r')(?![\w`-])')
    for fn in sorted(glob.glob('v*.txt')):
        p=KB+'verdicts/'+os.path.basename(fn)[1:-4]+'.md'; b=[]; cur=None
        for l in open(p):
            m=re.match(r'### (\S+) ',l)
            if m: cur=m[1]
            if not l.startswith('#'):
                parts=re.split(r'(\[[^\]]*\]\([^)]*\))',l)
                l=''.join(x if i%2 else rx.sub(lambda m:m[1] if m[1]==cur else f'[{m[1]}]({loc[m[1]]})',x) for i,x in enumerate(parts))
            b.append(l)
        open(p,'w').write(''.join(b))
    for fn in sorted(glob.glob('t*.src.md'))+['lessons.src.md']:
        if not os.path.exists(fn): continue
        out=KB+(fn[1:].replace('.src','') if fn[0]=='t' else 'lessons-solve.md')
        t=macro(open(fn).read()); 
        def idl(m):
            i=m[1]
            for r in led:
                if r[0]==i:
                    v=re.search(r'\[verdict\]\(([^)]*)\)',r[-1]); return f'[{i}]({v[1]})' if v else f'`{i}`'
            errs.append(('id',i,fn)); return i
        t=re.sub(r'<<([^<>]+)>>',idl,t)
        open(out,'w').write(t); print(os.path.basename(out),len(re.sub(r'\]\([^)]*\)',']',t).split()),'words')
    print('ledger rows',len(led)); print('ERRORS',errs)
main()
