import sys,os,tempfile
R='/home/claude/work/cc-vera/research/vs-ngspice'; sys.path.insert(0,R)
import compare as c
Z=R+'/zig-out/'; c.DRIVER={'A':Z+'vera/bin/vs-driver','B':Z+'release/bin/vs-driver'}
for n in (50,56,57,60,100,200,500):
    t=c.chain(n,False).core_text()
    with tempfile.TemporaryDirectory() as w:
        for v in 'AB':
            r=c.run_core(v,t,w,'x',1); print(n,v,r['iterations'],r.get('continuation'),str(r['plan'])[:0], flush=True)
print(str(r['plan'])[:600])
