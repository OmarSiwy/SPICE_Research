import subprocess,re,statistics as st,sys
R=int(sys.argv[1])
for spec in sys.argv[2:]:
    c,*x=spec.split('+'); g={}; steps=0
    for r in range(R):
        t=subprocess.run(['taskset','-c','1','bin/lab/bin/loops-driver','desc/'+c,'-','workers=1','repeats=1']+x,capture_output=True,text=True).stderr
        for a,b in re.findall(r'^cycles (\S+) (\d+)',t,re.M): g.setdefault(a,[]).append(int(b))
        g.setdefault('run_ms',[]).append(float(re.search(r'run 0 ms ([\d.]+)',t)[1])); steps=int(re.search(r'steps (\d+)\+',t)[1]); it=int(re.search(r'steps \S+ iterations (\d+)',t)[1])
    f=2.3e3 # cycles a us, checked against /proc/cpuinfo
    print(spec,'steps',steps,'iterations',it,'run ms %.1f'%st.median(g.pop('run_ms')))
    print('   us a step: '+', '.join(f"{k} {st.median(v)/f/steps:.2f}" for k,v in g.items() if k!='-'),flush=True)
