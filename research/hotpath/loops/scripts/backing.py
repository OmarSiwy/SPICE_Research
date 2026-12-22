import subprocess,re,statistics as st,sys
D='bin/native/bin/loops-driver'; R=int(sys.argv[1])
for case in sys.argv[2:]:
    c,*extra=case.split(',')
    got={}
    for r in range(R):
        for b in ('smp','retain','huge'):
            t=subprocess.run(['taskset','-c','1',D,c if c.startswith('case:') else 'desc/'+c,'-','workers=1','repeats=3','gpa='+b]+extra,capture_output=True,text=True).stderr
            for m in re.finditer(r'run (\d) ms ([\d.]+).*?minflt (\d+)',t): got.setdefault((b,m[1]),[]).append((float(m[2]),int(m[3])))
    s=[case]
    for b in ('smp','retain','huge'):
        for k in ('0','2'):
            v=got[(b,k)]; s.append(f"{b}#{k} {st.median(x[0] for x in v):.2f} ms/{v[0][1]} flt")
    print(' | '.join(s),flush=True)
