"""Four ways to take a MESFET's gate charge over a step, each along ngspice's own waveforms: how much charge lands at the wrong end.

Usage: NG=<ngspice 47> python3 mesfet_charge.py     (numpy)
A: `mesload.c`'s four-point difference. B: two functions of the volts whose sum is the whole charge, shared by the smooth sign of vds.
H, W, S: the whole charge into the gate, and the drain's share a capacitance times a rate, one-sided, turned by the sign of vds, or halved.
`now`: both capacitances times their rates by the integrator, which is better than what VerA makes of them (docs/DECISIONS.md M20).
The truth is A on steps of 0.25 ps.
"""
import subprocess,os,numpy as np
from math import sqrt
NG=os.environ["NG"]
class M:
    def __init__(s,cgs,cgd,pb,vto,alpha): s.__dict__.update(locals())
    def q(s,a,b,part=None):
        r=np.sqrt((a-b)**2+1/s.alpha**2); e1=.5*(a+b+r); e2=e1-r; n=np.sqrt((e1-s.vto)**2+.04); v=.5*(e1+s.vto+n); ext=np.where(v>=.5,(v-.5)/sqrt(1-.5/s.pb),0); w=np.minimum(v,.5)
        root=np.sqrt(1-w/s.pb); Q1=s.cgs*(2*s.pb*(1-root)+ext); Q2=s.cgd*e2; p1=.5*(1+(e1-s.vto)/n); cp=.5*(1+(a-b)/r); cm=1-cp
        if part=="caps": return s.cgs/root*p1*cp+s.cgd*cm, s.cgs/root*p1*cm+s.cgd*cp
        if part=="B": return cp*Q1+cm*Q2, cm*Q1+cp*Q2
        return Q1+Q2
def trap(t,v):  # the integrator's rate: backward Euler first, then the trapezoid
    d=np.zeros_like(v); h=np.diff(t); d[1]=(v[1]-v[0])/h[0]
    for k in range(2,len(t)): d[k]=2*(v[k]-v[k-1])/h[k-1]-d[k-1]
    return d
def put(t,i): return np.concatenate([[0],np.cumsum(.5*(i[1:]+i[:-1])*np.diff(t))])
def forms(m,t,a,b):
    """Charge into the source's and the drain's junction at every point, by each form."""
    cs,cd=m.caps=m.q(a,b,"caps"); q=m.q(a,b); q1=m.q(a[:-1],b[1:]); q2=m.q(a[1:],b[:-1]); f=lambda x:np.concatenate([[0],np.cumsum(x)])
    A=f(.5*(q[1:]-q1+q2-q[:-1])),f(.5*(q[1:]-q2+q1-q[:-1])); bs,bd=m.q(a,b,"B"); B=bs-bs[0],bd-bd[0]
    es,ed,g=cs*trap(t,a),cd*trap(t,b),trap(t,q); now=put(t,es),put(t,ed); whole=put(t,g); H=whole-now[1],now[1]; cp=.5*(1+(a-b)/np.sqrt((a-b)**2+1/m.alpha**2))
    d=put(t,cp*ed+(1-cp)*(g-es)); half=put(t,.5*g+.5*(ed-es)); return {"A":A,"B":B,"H":H,"W":(whole-d,d),"S":(whole-half,half),"now":now}
def wave(body,tran,nodes,opt=""):
    open("w.cir","w").write(f"t\n{body}{opt}.control\nset wr_singlescale\nset numdgt=14\n{tran}\nwrdata w.txt {' '.join(nodes)}\nquit\n.endc\n.end\n"); os.path.exists("w.txt") and os.remove("w.txt"); subprocess.run([NG,"-b","w.cir"],capture_output=True,timeout=20); w=np.loadtxt("w.txt").T; end=float(tran.split()[2][:-1])*1e-9; assert w[0][-1]>.999*end,(tran,w[0][-1]); return w[:,np.r_[True,np.diff(w[0])>0]]
CARD=".model zn nmf vto=-1.5 beta=10m alpha=2 lambda=0.05 cgs=0.3p cgd=0.05p\n"
D={"switch":("vdd vdd 0 3\nrd vdd d 100\nvg g 0 pulse(-2 0 0.5n 0.05n 0.05n 1n 3n)\nrg g x 20\nz1 d x 0 zn\n"+CARD,"tran 0.01n 5n",["v(x)","0*v(x)","v(d)"]),
 "drain into the linear region":("vdd vdd 0 3\nrd vdd d 2k\ncl d 0 50f\nvg g 0 pulse(-2 0 0.5n 0.05n 0.05n 1n 3n)\nrg g x 20\nz1 d x 0 zn\n"+CARD,"tran 0.01n 5n",["v(x)","0*v(x)","v(d)"]),
 "pass transistor":("va a 0 pulse(0 2 0.2n 0.1n 0.1n 0.9n 2n)\nra a s 100\ncd d 0 100f\nrd d 0 10k\nvg g 0 pulse(-2 0.3 0.5n 0.05n 0.05n 1n 3n)\nrg g x 50\nz1 d x s zn\n"+CARD,"tran 0.01n 5n",["v(x)","v(s)","v(d)"])}
D["pass, ends exchanged"]=(D["pass transistor"][0].replace("z1 d x s","z1 s x d"),D["pass transistor"][1],["v(x)","v(d)","v(s)"])
D["twenty periods, drain on 30f"]=("vdd vdd 0 2\nrd vdd d 3k\ncl d 0 30f\nvg g 0 pulse(-2 0 0.1n 0.05n 0.05n 0.2n 0.5n)\nrg g x 20\nz1 d x 0 zn\n"+CARD,"tran 0.01n 10n",["v(x)","0*v(x)","v(d)"])
if __name__=="__main__":
    m=M(.3e-12,.05e-12,1.,-1.5,2.)
    for n,(b,tr,no) in D.items():
        F=wave(b,tr+" 0 0.25p",no,".options reltol=1e-5 vntol=1e-8 abstol=1e-12\n"); tf=F[0]; ref=forms(m,tf,F[1]-F[2],F[1]-F[3])["A"]; swing=np.ptp(ref[0]),np.ptp(ref[1])
        G=wave(b,tr,no); t=G[0]; keep=np.r_[True,np.diff(t)>0]; t=t[keep]; a=np.interp(t,tf,F[1]-F[2]); d=np.interp(t,tf,F[1]-F[3]); print('   vgs from %.2f to %.2f, vgd from %.2f to %.2f'%(a.min(),a.max(),d.min(),d.max()))
        print(f"{n}: {len(t)} points of ngspice's own grid, charge moved {swing[0]*1e15:.0f} fC at the source, {swing[1]*1e15:.0f} at the drain; worst error, and what is left at the end, fC")
        for k,(s,dr) in forms(m,t,a,d).items():
            es=s-np.interp(t,tf,ref[0]); ed=dr-np.interp(t,tf,ref[1]); print(f"   {k:4} source {np.abs(es).max()*1e15:7.2f} {es[-1]*1e15:7.2f}   drain {np.abs(ed).max()*1e15:7.2f} {ed[-1]*1e15:7.2f}   gate {np.abs(es+ed).max()*1e15:7.2f} {(es+ed)[-1]*1e15:7.2f}")
