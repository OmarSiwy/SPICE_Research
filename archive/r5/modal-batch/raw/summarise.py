import re,glob,statistics as st,collections
R='/home/claude/work/r5/modal-batch/raw/'
def rng(v,f='%.2f'): return f'med {f%st.median(v)} [{f%min(v)}, {f%max(v)}] n={len(v)}'
for c in ('container-1','container-2'):
    D=collections.defaultdict(list); bad=[]
    for p in sorted(glob.glob(R+c+'/pass*.txt')):
        t=open(p).read(); N={}
        best={}
        for l in t.split('\n'):
            f=l.split('\t')
            if f[0]=='barrier' and f[1]=='16' and f[2]=='16' and 'park' not in f[4]: best[f[3]+' '+f[4]]=(int(f[5]),int(f[6]))
            if f[0]=='newton' and len(f)>6:
                N[f[1],f[2][:10],f[3],f[4]]=(float(f[5].split()[0]),float(f[6][:-1]))
                if f[7]!='same bits': bad.append((p,l))
            if 'bitwise NO' in l or l.rstrip().endswith(': NO') : bad.append((p,l))
            m=re.match(r'(tran_\S+)\s+(\S+)\s+workers\s+(\d+):\s+([\d.]+)',l)
            if m: N[m[1],m[2],int(m[3])]=float(m[4])
            m=re.match(r'n (\d+) threads (\d+): median ([\d.]+) us.*speedup ([\d.]+)',l)
            if m: D['thin',m[1],m[2]].append(float(m[4])); D['thin us',m[1],m[2]].append(float(m[3]))
            m=re.match(r'front (\d+), (\d+) pivots, threads (\d+): median .*\(([\d.]+) ns.*speedup ([\d.]+)',l)
            if m: D['front',m[1],m[2],m[3]].append(float(m[5])); D['front ns/pair',m[1],m[2],m[3]].append(float(m[4]))
        for m in re.finditer(r'### ./pipe (\S+) (\S+) (\S+) 20 0 (\d+)\n.*?, ([\d.]+)x;',t): D['pipe',m[1],m[4]].append(float(m[5]))
        if best:
            k=min(best,key=lambda k:best[k]); D['K1 med',].append(best[k][0]); D['K1 p90',].append(best[k][1]); 
            for q in best: D['bar',q].append(best[q][0])
        for q,v in N.items():
            if len(q)==4 and q[3] in('16',): D['newton x',q[0],q[1],q[2]].append(v[1]); D['newton us',q[0],q[1],q[2]].append(v[0])
        for case in ('tran_post_200','tran_post_2k'):
            a=N.get((case,'phased SPM','spin50us+park','16'));b=N.get((case,'partitione','spin50us+park','16'))
            if a and b: D['R6/R1',case].append(a[0]/b[0])
        for h in('spin','spin50us+park'):
            a=N.get(('tran_chain_1k','fork-join,',h,'16'));b=N.get(('tran_chain_1k','the same, ',h,'16'))
            if a and b: D['K3 gain %',h].append((a[0]/b[0]-1)*100)
        for case in ('tran_chain_100','tran_post_200'):
            if (case,'lockstep',8) in N:
                D['team best<=8',case].append(min(N[case,m,w] for m in('fork','lockstep') for w in(1,2,4,6,8)))
                D['fork/lockstep @8',case].append(N[case,'fork',8]/N[case,'lockstep',8]); D['fork/lockstep @16',case].append(N[case,'fork',16]/N[case,'lockstep',16])
    print('=====',c,'bad bits',bad)
    for k in sorted(D,key=str): print('  ',' '.join(k),rng(D[k]))
