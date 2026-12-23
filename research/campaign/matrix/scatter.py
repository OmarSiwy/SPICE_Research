import json,statistics as st,sys
rows=[json.loads(l) for l in open(sys.argv[1]) if l.startswith('{')]
ng=rows[0]['ngspice_error']; out={}
for k in (0,1): out[k]=[r['error'] for r in rows[1:] if r['idea'].endswith('whole_matrix=%d'%k)]
print('exact',rows[0]['error'],'ngspice',ng)
for i,n in ((0,'worst'),(1,'rms')):
    v={k:[e[i] for e in out[k]] for k in out}
    for k in v: print(n,'whole=%d'%k,len(v[k]),'mean %.5f sd %.5f min %.5f max %.5f'%(st.mean(v[k]),st.stdev(v[k]),min(v[k]),max(v[k])))
    d=st.mean(v[1])-st.mean(v[0]); se=(st.variance(v[0])/len(v[0])+st.variance(v[1])/len(v[1]))**.5
    print(n,'difference %.2f%% of ngspice, standard error %.2f%%; sd of today %.2f%%'%(100*d/ng[i],100*se/ng[i],100*st.stdev(v[0])/ng[i]))
