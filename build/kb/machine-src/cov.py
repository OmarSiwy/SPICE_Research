import re,sys,runpy,io,contextlib,os
S=os.path.dirname(os.path.abspath(__file__))
with contextlib.redirect_stdout(io.StringIO()):
    g=runpy.run_path(S+'/gen.py')
K,AL,heads,sec=g['K'],g['AL'],g['heads'],g['sec']
m={}
for l in open(S+'/covmap.txt'):
    if l.startswith('#') or not l.strip(): continue
    a,h,w=[x.strip() for x in l.split('¦')]; m.setdefault(a,[]).append((h.replace('`',''),w,[0]))
rows=[]
for a,L in m.items():
    seen=set(); cnt={}
    for t,s in heads(AL[a])[1:]:
        c=[x for x in L if t.startswith(x[0])]
        c.sort(key=lambda x:-len(x[0]))
        if a=='RESEARCH' and t.startswith('1. Nested'): c=[x for x in L if x[0]=='1. Nested']
        if not c:
            if a in('r1','r2') and re.match(r'(A\d+|B\d+|C\.\d|The rest|Round-1)',t): 
                rows.append((a,t,'ideas-gpu.tsv '+t.split('.')[0]+' and the topic it names')); continue
            if a in('es06',) : continue
            print('UNCOVERED',a,t); continue
        c[0][2][0]+=1; rows.append((a,t,c[0][1]))
    for h,w,n in L:
        if not n[0]: print('UNUSED',a,h)
# decisions by id
led=set(l.split('\t')[0] for l in open(K+'ideas-machine.tsv'))
oth={}
for l in open(S+'/other-12h.txt'):
    c=l.split('¦')[0]; c=re.sub(r'\([^)]*\)','',c)
    for r in re.finditer(r'([A-Z]+)(\d+)(?: to ([A-Z]+)?(\d+))?',c):
        for n in range(int(r[2]),int(r[4] or r[2])+1): oth[f'{r[1]}{n}']=1
out=[]
for i,s in ((i,s) for i,s in re.findall(r'^\*\*([A-Z]+-?[A-Z]*\d*)\. ',open(K+'../DECISIONS.md').read(),re.M) and [(x,0) for x in re.findall(r'^\*\*([A-Z]+-?[A-Z]*\d*)\. ',open(K+'../DECISIONS.md').read(),re.M)]):
    if f'D-{i}' in led: w=f'D-{i}'+('; also 12h' if i in oth else '')
    elif i in oth: w='verdicts/12h-other-recorded-decisions.md'
    elif i=='TK8': w='D-TK8'
    else: print('DECISION',i); w='?'
    out.append(('DECISIONS',i,w))
T=['source\tsection\twhere it went']
for a,t,w in rows: T.append(f'{AL[a]}\t{t}\t{w}')
for a,t,w in out: T.append(f'../DECISIONS.md\t{t}\t{w}')
T.append('../DECISIONS.md\tBrief 6.1, 6.6, 6.10 and "Brief section 6"\tF15 in 12h; D-TK8; 14 topic; D-6.2')
T.append('../DECISIONS.md\tToolchain notes\ttopic 09')
req={1:'D-O2',15:'D-L8, D-K5',19:'D-RM8',20:'V3 in 12h',21:'SS2 in 12h',22:'D-RM5',26:'not relevant: an owner for one loop',27:'D-SS9, D-M6',28:'D-M6',29:'RQ-29, D-L7',30:'not relevant: compile time of two models',31:'D-SS5, D-PA2',32:'D-SS11',33:'D-SS10',36:'RQ-36, D-K15',38:'RQ-38',39:'RQ-39',40:'D-P9',41:'D-P9, D-D7',44:'D-D8; topic 10',45:'D-ML4',46:'D-ML4',13:'D-L7',8:'D-TK8',7:'BN-Inner',9:'BN-Inner',10:'D-B4',11:'P7 in 12h',18:'D-B4'}
for n in range(1,47): T.append(f'../REQUESTS.md\trequest {n}\t{req.get(n,"not relevant: done, plumbing between builders")}')
for n,w in (('case table','13 topic, comparison table row 3'),('evaluations and ns per evaluation','NG-Kernel, NG-Wave'),('time loop and work outside the model','13 topic, The answer'),('pinned and development rows','NG-OSDI, D-TK8, D-K14'),('load and process notes','not relevant: run conditions')): T.append(f'../../research/vs-ngspice/logs/tables.md\t{n}\t{w}')
T.append('sources/lead/round3-AUDIT.md\t(whole file)\tidentical to sources/r3/audit/AUDIT.md, above'); T.append('sources/lead/round4-AUDIT.md\t(whole file)\tidentical to sources/r4/audit/AUDIT.md, above')
# every ledger id named exists
allid=set()
for f in ('machine','solve','linear','gpu','device'):
    p=K+f'ideas-{f}.tsv'
    if os.path.exists(p): allid|={l.split('\t')[0] for l in open(p)}
for l in T[1:]:
    for i in re.findall(r'\b(?:D|ES15|ES06|RS|RQ|NG|BN|REF|T|R[1-4])-[A-Za-z0-9.]+(?:-[A-Z]+)?\b|\bES-C\d\b',l.split('\t')[2]):
        if i.rstrip('.') not in allid and i not in('R1-A4',): print('NO ID',i,l[:80])
open(K+'coverage-machine.tsv','w').write('\n'.join(T)+'\n'); print(len(T)-1,'coverage rows')
