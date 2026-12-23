"""Do the transistors that only coupling wakes ripple about a rest, or drift? python3 -I drift.py <deck> <census> <waveform> <supply>, as wakings.py."""
import os, sys
import numpy as np
src=open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'wakings.py')).read()
deck,census,wave,vdd=sys.argv[1:5]; sys.argv=[0,deck,census,wave,vdd]
i=src.index('deck, census, wave'); j=src.index('steps = rows - 1'); exec(src[i:j]); steps=rows-1
k=src.index('def swinging'); l=src.index('most = w["moved"]'); exec(src[k:l])
q=swinging(.1*VDD); at=np.searchsorted(t,w['time']*(1-1e-9)); dv=w['device']
own=q[at,pins[dv,0]]|q[at,pins[dv,1]]|(q[at,pins[dv,2]]&~supply[pins[dv,2]])
W=40; D=len(devices); n=(steps//W)
u=np.stack([v[:,pins[:,0]]-v[:,pins[:,2]],v[:,pins[:,1]]-v[:,pins[:,2]],v[:,pins[:,3]]-v[:,pins[:,2]]])
cnt=np.zeros((n+1,D)); m=~own; np.add.at(cnt,(np.minimum((at[m]-1)//W,n),dv[m]),1)
rat=[];wt=[];net_=[]
for b in range(n):
    s=u[:,b*W:(b+1)*W+1]; tv=np.abs(np.diff(s,axis=1)).sum(1); net=np.abs(s[:,-1]-s[:,0]); r=(net.max(0))/np.maximum(tv.max(0),1e-12)
    ok=cnt[b]>=W/4; rat.append(r[ok]); wt.append(cnt[b][ok]); net_.append(net.max(0)[ok])
r=np.concatenate(rat);c=np.concatenate(wt);nn=np.concatenate(net_)
print(deck.split('/')[-1],f"coupling and ripple wakings {m.sum()}, of them in windows of {W} steps with a waking every fourth step or more: {c.sum()/m.sum():.0%}")
for a,lo,hi in(("returns (net under a fifth of the path)",-1,.2),("between",.2,.8),("drifts one way (over four fifths)",.8,9)): z=(r>lo)&(r<=hi); print(f"   {a}: {c[z].sum()/c.sum():.0%}, median net move {1e3*np.median(nn[z]) if z.any() else 0:.2f} mV")
