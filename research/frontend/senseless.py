#!/usr/bin/env python3
"""Senseless numbers in every place of every card, for a build with its safety on: what a user can type must never reach an assertion.

Usage: python3 -I senseless.py <circuit-spice of `build safe`>. 1,924 decks in some six minutes; prints those that neither ran nor were refused:
a panic with its line, or `time` for one over 20 s, which is no fault by itself. First run, 25 December 2026: .hb over 100 harmonics wrote
past its arrays, and times of 1e-300 s met an assertion of the clock."""
import tempfile,subprocess,resource,itertools,sys,os,re
from concurrent.futures import ThreadPoolExecutor
P=sys.argv[1]
base='x\nv1 a 0 dc 0.7 ac 1 sin(0.7 0.5 1meg)\nr1 a b 1k\nc1 b 0 100p\nd1 b 0 dm\n.model dm d is=1e-14 cjo=1p\n'
port='x\nv1 a 0 dc 0 ac 1 portnum 1 z0 50\nr1 a b 50\nv2 b 0 dc 0 portnum 2 z0 50\n'
N=['0','1','2','3','7','8','9','15','16','17','31','32','33','63','64','65','100','101','127','128','129','200','255','256','257','401','1000','4096','4097','1e5','1e9','1e19','-1','0.5','1.5','nan','1e-300']
cards={
'hb':['.hb 1meg {}'],'pss':['.pss 1meg 1u steps={}','.pss 1meg {}'],'pac':['.hb 1meg 8\n.hbac dec 1 1k 10k harmonics={}','.pac 1meg dec 1 1k 10k harmonics={}','.pac 1meg dec {} 1k 10k'],
'pnoise':['.pnoise v(b) v1 1meg dec 1 1k 10k harmonics={}','.hb 1meg 8\n.hbnoise v(b) v1 dec 1 1k 10k harmonics={}'],
'ac':['.ac dec {} 1k 1meg','.ac lin {} 1k 1meg','.ac oct {} 1k 1meg','.ac dec 3 {} 1meg','.ac dec 3 1k {}'],'noise':['.noise v(b) v1 dec {} 1k 1meg','.noise v(b) v1 dec 3 1k 1meg {}'],
'dc':['.dc v1 0 1 {}','.dc v1 0 {} 0.1','.dc v1 0 1 0.1 v1 0 1 {}'],'tran':['.tran 1n {}','.tran {} 1u','.tran 1n 1u {}','.tran 1n 1u 0 {}','.tran 1n 1u\n.trannoise v(b) points={}','.tran 1n 1u\n.four 1meg {} v(b)','.tran 1n 1u\n.fft v(b) np={}','.tran 1n 1u\n.four {} v(b)'],
'step':['.op\n.step r1 1k 2k {}','.param q=1\n.op\n.step param q 1 {} 1'],'mc':['.op\n.mc {} 0.05','.op\n.mc 3 {}','.op\n.mc 3 0.05 seed={}'],
'opt':['.option maxord={}\n.tran 1n 1u','.option itl1={}\n.op','.option itl4={}\n.tran 1n 1u','.option reltol={}\n.op','.option gmin={}\n.op','.option temp={}\n.op','.option numdgt={}\n.op','.option gminsteps={}\n.op','.option srcsteps={}\n.op'],
'meas':['.tran 1n 1u\n.meas tran q find v(b) at={}','.tran 1n 1u\n.meas tran q when v(b)=0.5 cross={}','.tran 1n 1u\n.meas tran q trig v(a) val=0.7 rise={} targ v(b) val=0.5 fall=1'],
'src':['v9 c 0 pulse(0 1 0 1n 1n 5n {})\nr9 c 0 1k\n.tran 1n 1u','v9 c 0 pulse(0 1 0 1n 1n 5n 10n {})\nr9 c 0 1k\n.tran 1n 1u','r9 a 0 {}\n.op','c9 a 0 {}\n.tran 1n 1u','l9 a z {}\nr9 z 0 1k\n.tran 1n 1u','d9 b 0 dm {}\n.op','t9 a 0 y 0 z0=50 td={}\nr9 y 0 50\n.tran 1n 1u','u9 a y 0 um l=1 n={}\n.model um urc k=2 fmax=1g rperl=1k cperl=1p\nr9 y 0 1k\n.tran 1n 1u'],
}
decks=[(base+c.format(n)+'\n.end\n',c.format(n)) for k in cards for c in cards[k] for n in N]
decks+=[(port+'.sp dec {} 1k 1meg\n.end\n'.format(n),'.sp dec '+n) for n in N]
os.chdir(tempfile.mkdtemp(dir='/dev/shm')); os.makedirs('d')
def lim(): resource.setrlimit(resource.RLIMIT_CPU,(20,20)); resource.setrlimit(resource.RLIMIT_AS,(40<<30,40<<30)); resource.setrlimit(resource.RLIMIT_CORE,(0,0))
def go(x):
    i,(t,name)=x; f=f'd/{i}.cir'; open(f,'w').write(t)
    try: p=subprocess.run([P,f,'threads=1',f'out=d/{i}.out'],capture_output=True,text=True,timeout=40,preexec_fn=lim)
    except subprocess.TimeoutExpired: return i,name,'time',''
    out=p.stdout+p.stderr; os.system(f'rm -f d/{i}.out*')
    m=re.search(r'panic: .*|integer overflow.*|error: OutOfMemory.*',out); at=re.search(r'spice-tree/(src/\S+:\d+)',out)
    return i,name,p.returncode,(m[0] if m else '')+(' '+at[1] if at and m else '')
r=list(ThreadPoolExecutor(8).map(go,enumerate(decks)))
bad=[x for x in r if x[2] not in (0,1,2)]
print(len(r),'decks;',len(bad),'neither run nor refused')
for x in bad: print(x[0],repr(x[1]),x[2],x[3][:150])
