"""DC currents of the level 2 cards with VMAX that the coverage circuits hold, ours against ngspice 47, both directions of the channel.
Usage: python3 -I mos2_vmax.py <circuit-spice> <ngspice> <deck.txt>... [cards=N]"""
import csv,os,re,subprocess,sys,tempfile
spice,ng=sys.argv[1:3]; decks=[a for a in sys.argv[3:] if "=" not in a]; most=int(dict(a.split("=") for a in sys.argv[3:] if "=" in a).get("cards",6))
for deck in decks:
    cards=[l for l in open(deck) if l.startswith("card ") and l.split()[2]=="mos2" and "vmax=" in l]; step=max(1,len(cards)//most); wrong=worst=points=0; where=None; hit=0
    for l in cards[::step][:most]:
        geometry,parameters=re.search(r"geometry (.*?) parameters (.*)",l).groups(); p=dict(x.split("=") for x in parameters.split()); kind="pmos" if float(p.pop("type","1"))<0 else "nmos"; p.pop("m",None); sign=-1 if kind=="pmos" else 1
        g=" ".join(x for x in geometry.split() if not x.startswith("m=")); model=f".model n {kind}(level=2 "+" ".join(f"{k}={v}" for k,v in p.items())+")"; bad=0
        for vg in (1,1.5,2,2.5,3,4,5):
            for vs in (0,1,2):
                head=f"t\n{model}\nvg g 0 {sign*vg}\nvs s 0 {sign*vs}\nvd d 0 0\nm1 d g s 0 n {g}\n"; sweep=f"dc vd 0 {sign*5} {sign*0.05}"
                with tempfile.TemporaryDirectory(dir="/dev/shm") as f:
                    open(f+"/n.cir","w").write(head+f".options reltol=1e-6\n.control\nset numdgt=10\n{sweep}\nprint i(vd)\nquit\n.endc\n.end\n"); open(f+"/o.sp","w").write(head+f".options reltol=1e-6\n.{sweep}\n.end\n")
                    a=[float(x.split()[2]) for x in subprocess.run([ng,"-b",f+"/n.cir"],capture_output=True,text=True).stdout.splitlines() if re.match(r"\d+\s+\S+\s+\S+\s*$",x)]
                    subprocess.run([spice,f+"/o.sp","out="+f+"/o.csv"],capture_output=True)
                    r=list(csv.reader(open(f+"/o.csv"))); i=r[0].index("i(vd)"); b=[float(x[i]) for x in r[1:]]
                assert len(a)==len(b)==101,(len(a),len(b))
                for k,(x,y) in enumerate(zip(a,b)):
                    points+=1
                    if abs(x-y)>0.01*max(abs(x),abs(y))+1e-9: wrong+=1; bad+=1
                    if abs(x)>1e-7 and abs(y/x-1)>worst: worst=abs(y/x-1); where=(l.split()[1],vg,vs,round(k*.05,2),f"{x:.3g}",f"{y:.3g}")
        hit+=bad>0
    print(f"{os.path.basename(deck):16s} {min(most,len(cards[::step]))} of {len(cards)} cards, {hit} with a wrong current; {wrong} of {points} points off by over 1%, the worst {worst:.3g} at card, vg, vs, vd, ngspice, ours {where}",flush=True)
