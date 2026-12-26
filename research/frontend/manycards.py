#!/usr/bin/env python3
"""Two to six analysis cards in one deck, permuted, for a build with its safety on: what one card leaves behind must not reach the next.

Usage: python3 -I manycards.py <circuit-spice of `build safe`>. 1,374 decks in some ten minutes; prints those that neither ran nor were refused, by panic.
Each of its circuits has an operating point, so no query in it ends without an answer: a `.sens` that crashed there it could not see. Those cards
stand in one test of tests/frontend/root.zig, every kind behind a point that is not found."""
import tempfile,subprocess,resource,sys,os,re,random,itertools
from concurrent.futures import ThreadPoolExecutor
P=sys.argv[1]
drv='x\nv1 a 0 dc 0.7 ac 1 sin(0.7 0.5 1meg)\nr1 a b 1k\nc1 b 0 100p\nd1 b 0 dm\n.model dm d is=1e-14 cjo=1p\n'
osc='x\nb1 x 0 i=1e-3*v(x)*v(x)*v(x)/3-1e-3*v(x)\nl1 x 0 1u\nc1 x 0 1n\nr1 x 0 10k\nv1 q 0 dc 0 ac 1\nr2 q x 1meg\n'
port='x\nv1 a 0 dc 0 ac 1 portnum 1 z0 50\nr1 a b 50\nv2 b 0 dc 0 portnum 2 z0 50\n'
C={'op':['.op']*4,'dc':['.dc v1 0 1 0.1','.dc v1 0 0.5 0.01','.dc v1 1 0 -0.25','.dc temp 0 50 10'],'ac':['.ac dec 1 1k 10k','.ac dec 7 1k 1meg','.ac lin 1 1k 1k','.ac oct 3 1k 64k'],
'tran':['.tran 10n 1u','.tran 1n 0.2u','.tran 5n 2u 1u','.tran 10n 0.5u 0 1n'],'noise':['.noise v(b) v1 dec 1 1k 10k','.noise v(b) v1 dec 5 1k 1meg','.noise v(a,b) v1 lin 1 1k 1k','.noise v(b) v1 dec 2 1 1k'],
'tf':['.tf v(b) v1','.tf v(a) v1','.tf v(a,b) v1','.tf i(v1) v1'],'sens':['.sens v(b)','.sens v(a)','.sens v(b) ac dec 1 1k 10k','.sens v(a,b)'],'pz':['.pz a 0 b 0 vol pz','.pz a 0 b 0 vol pol','.pz a 0 b 0 cur pz','.pz a 0 b 0 vol zer'],
'pss':['.pss 1meg','.pss 1meg 100','.pss 1meg 200','.pss 2meg 300'],'hb':['.hb 1meg 8','.hb 1meg 16','.hb 1meg 24','.hb 2meg 40'],'pac':['.pac 1meg dec 1 1k 10k','.pac 1meg dec 3 1k 100k','.pac 1meg lin 1 1k 1k','.pac 2meg dec 1 1k 10k'],
'pnoise':['.pnoise v(b) v1 1meg dec 1 1k 10k','.pnoise v(a) v1 1meg dec 2 1k 10k','.pnoise v(b) v1 2meg lin 1 1k 1k','.pnoise v(a,b) v1 1meg dec 1 1k 10k'],
'hbac':['.hb 1meg 8\n.hbac dec 1 1k 10k','.hb 1meg 16\n.hbac dec 3 1k 10k','.hb 1meg 5\n.hbnoise v(b) v1 dec 1 1k 10k','.hb 2meg 9\n.hbnoise v(a) v1 dec 2 1k 10k'],
'trannoise':['.tran 10n 1u\n.trannoise v(b) points=5','.tran 10n 0.5u\n.trannoise v(b) time=0.2u','.tran 5n 1u\n.trannoise v(a) points=50','.tran 10n 1u\n.trannoise v(a,b) points=1'],
'four':['.tran 10n 3u\n.four 1meg v(b)','.tran 10n 2u\n.fft v(b) np=64','.tran 10n 4u\n.four 1meg v(a) v(b)','.tran 10n 1u\n.fft v(a) np=1024'],
'step':['.op\n.step r1 1k 2k 0.5k','.op\n.step param q 1 3 1','.op\n.mc 5 0.05','.op\n.step temp list -40 27 125']}
oscs=['.hb v(x) 5meg 8','.hb v(x) 5meg 16','.hb v(x) 5meg 24','.hb v(x) 5meg 40','.pss v(x) 5meg','.pss v(x) 5meg 100','.pss v(x) 5meg 300']
sp=['.sp dec 1 1k 10k','.sp dec 5 1k 1meg','.sp lin 1 1k 1k','.sp dec 2 1k 100k donoise']
decks=[]
for k,v in C.items():
    for n in (2,3,4):
        for p in itertools.permutations(v,n):
            if n==4 and random.Random(str(p)).random()>0.4: continue
            decks.append((drv+'.param q=1\n'+'\n'.join(p),k))
r=random.Random(7); every=[c for v in C.values() for c in v if '.step' not in c and '.mc' not in c]
for i in range(400): decks.append((drv+'\n'.join(r.sample(every,r.randint(2,6)))+(r.choice(['','\n.step r1 1k 3k 1k','\n.temp -40 27 125'])),'mixed'))
for n in (2,3,4):
    for p in itertools.permutations(oscs,n):
        if n<3 or r.random()<0.12: decks.append((osc+'\n'.join(p),'osc'))
for n in (2,3,4): decks+=[(port+'\n'.join(p),'sp') for p in itertools.permutations(sp,n)]
os.chdir(tempfile.mkdtemp(dir='/dev/shm')); os.makedirs('m')
def lim(): resource.setrlimit(resource.RLIMIT_CPU,(60,60)); resource.setrlimit(resource.RLIMIT_AS,(40<<30,40<<30)); resource.setrlimit(resource.RLIMIT_CORE,(0,0))
def go(x):
    i,(t,k)=x; f=f'm/{i}.cir'; open(f,'w').write(t+'\n.end\n')
    try: p=subprocess.run([P,f,f'threads={1+3*(i%2)}',f'out=m/{i}.out'],capture_output=True,text=True,timeout=120,preexec_fn=lim)
    except subprocess.TimeoutExpired: return i,k,'time',''
    o=p.stdout+p.stderr; os.system(f'rm -f m/{i}.out*'); m=re.search(r'panic: .*',o); at=re.search(r'spice-tree/(src/\S+:\d+)',o)
    ref=len(re.findall('refused',o)); return i,k,p.returncode,(m[0] if m else '')+(' '+at[1] if at and m else ''),ref
R=list(ThreadPoolExecutor(6).map(go,enumerate(decks))); bad=[x for x in R if x[2] not in (0,1,2)]
print(len(R),'decks of several cards;',sum(x[2]==0 for x in R),'ran whole;',len(bad),'neither ran nor refused')
seen={}
for x in bad: seen.setdefault((x[1],x[2],x[3][:130]),[]).append(x[0])
for k,v in seen.items(): print(k,len(v),v[:4])
import collections; print(collections.Counter((x[1],x[2]) for x in R))
