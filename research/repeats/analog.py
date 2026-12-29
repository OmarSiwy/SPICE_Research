"""Six analogue arrays as decks, for folded.py: a mirror of 256 cascoded cells, a current-steering converter of 255 unary cells (its code steps from 100 to 150), the same with 0.5 ohm of ground wire between cells, an amplifier drawn in 32 fingers with a resistance in each gate, a flash converter of 63 comparators, 32 x 32 pixels in equal light with a wire a column.
    python3 analog.py    writes them into the folder it stands in; the save lines of the run of 28 December are in logs/analog.txt"""
card=""".model n nmos level=54 version=4.8 toxe=2.2n vth0=0.32 k1=0.35 k2=-0.0186 u0=0.028 vsat=1.1e5 ndep=2.5e17 xj=60n voff=-0.09 nfactor=1.3 eta0=0.03 cgso=0.25n cgdo=0.25n
.model p pmos level=54 version=4.8 toxe=2.3n vth0=-0.33 k1=0.36 k2=-0.0186 u0=0.0095 vsat=0.9e5 ndep=2.3e17 xj=70n voff=-0.09 nfactor=1.4 eta0=0.03 cgso=0.25n cgdo=0.25n
"""
def out(name,lines): open(name+".cir","w").write("* "+name+"\n"+card+"\n".join(lines)+"\n.options reltol=1e-3\n.tran 0.2n 40n\n.end\n")
S=["vdd v 0 1.2"]
# 1 a mirror of 256 cascoded unit cells, all into one load
L=S+["rref v b 40k","mr b b 0 0 n w=2u l=0.3u","vc c 0 0.8","rl v o 100","cl o 0 1p","vstep x 0 pulse(0 0.05 5n 1n 1n 15n 40n)","rx x o 1k"]
for k in range(256): L+=[f"m{k} d{k} b 0 0 n w=2u l=0.3u",f"mc{k} o c d{k} 0 n w=2u l=0.1u"]
out("mirror",L)
# 2 a current-steering converter, 255 unary cells, the code steps from 100 to 150 on
def dac(name,wire):
    L=S+["rref v b 40k","mr b b 0 0 n w=2u l=0.3u","rp v op 50","rn v on 50","cp op 0 1p","cn on 0 1p","von h 0 1.0","voff l 0 0.2","vs s 0 pulse(0.2 1.0 5n 0.1n 0.1n 15n 40n)","vsb sb 0 pulse(1.0 0.2 5n 0.1n 0.1n 15n 40n)"]
    for k in range(255):
        a,z=("h","l") if k<100 else ("s","sb") if k<150 else ("l","h"); g="0"
        if wire: g=f"g{k}"; L.append(f"rg{k} g{k} {'0' if k==0 else f'g{k-1}'} 0.5")
        L+=[f"m{k} t{k} b {g} 0 n w=2u l=0.3u",f"ma{k} op {a} t{k} 0 n w=1u l=0.1u",f"mb{k} on {z} t{k} 0 n w=1u l=0.1u",f"ct{k} t{k} 0 2f"]
    out(name,L)
dac("steering_dac",False); dac("steering_dac_wire",True)
# 3 an amplifier whose devices are drawn as 32 fingers with a dummy resistance in each gate
L=S+["vcm ip 0 dc 0.6 sin(0.6 0.01 50meg)","vim im 0 0.6","rib v b 15k"]
F=lambda n,d,g,s,b,t,w:[x for f in range(32) for x in (f"m{n}{f} {d} q{n}{f} {s} {b} {t} w={w} l=0.2u",f"rq{n}{f} {g} q{n}{f} 50")]
L+=F("b","b","b","0","0","n","1u")+F("t","t","b","0","0","n","2u")+F("1","x","ip","t","0","n","2u")+F("2","y","im","t","0","n","2u")+F("3","x","x","v","v","p","3u")+F("4","y","x","v","v","p","3u")+F("5","o","y","v","v","p","6u")+F("6","o","b","0","0","n","2u")+["cc y o 1p","cl o 0 2p"]
out("fingers",L)
# 4 a flash converter: 63 comparators on a ladder; 5 an array of 32 x 32 pixels in equal light, with a wire a column
L=S+["vi i 0 pulse(0.2 1.0 1n 30n 1n 5n 40n)","r0 v l0 100"]
for k in range(63): L+=[f"rr{k} l{k} l{k+1} 10",f"mt{k} t{k} b{k} 0 0 n w=2u l=0.2u",f"vb{k} b{k} 0 0.5",f"m1{k} x{k} i t{k} 0 n w=2u l=0.1u",f"m2{k} y{k} l{k} t{k} 0 n w=2u l=0.1u",f"m3{k} x{k} x{k} v v p w=2u l=0.1u",f"m4{k} y{k} x{k} v v p w=2u l=0.1u"]
out("flash",L+["rz l63 0 100"])
L=S+["vr r 0 pulse(1.2 0 2n 0.2n 0.2n 30n 40n)","vb b 0 0.5"]
for j in range(32):
    L+=[f"ml{j} c{j}_0 b 0 0 n w=4u l=0.3u"]
    for i in range(32):
        L+=[f"rc{j}_{i} c{j}_{i} c{j}_{i+1} 2",f"mr{j}_{i} v r f{j}_{i} 0 n w=0.4u l=0.1u",f"rp{j}_{i} f{j}_{i} 0 100meg",f"cf{j}_{i} f{j}_{i} 0 5f",f"ms{j}_{i} v f{j}_{i} c{j}_{i} 0 n w=1u l=0.1u"]
out("pixels",L)
