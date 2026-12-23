import sys,statistics as st
GHz=float(sys.argv[2]) if len(sys.argv)>2 else 2.1
d={};cur=None
for l in open(sys.argv[1]):
    w=l.split()
    if not w: continue
    if w[0]=="case": cur=d.setdefault(w[1],{}); continue
    if w[0]=="stage": cur.setdefault(w[1],[]).append(int(w[2]))
    if w[0]=="counts": cur["c"]={w[i]:int(w[i+1]) for i in range(1,len(w),2)}
    if w[0]=="region": cur.setdefault("ev",[]).append(int(w[4])/1e6)
    if w[0]=="run_ns": cur.setdefault("run",[]).append(int(w[1])/1e6)
for c,v in d.items():
    n=v["c"]; tot=0
    print(f"== {c}: evaluate {st.median(v['ev']):.1f} of {st.median(v['run']):.0f} ms; tested {n['tested']}, woken {n['woken']} ({100*n['woken']/n['tested']:.0f}%), ranges {n['ranges']} of them asleep {100*n['empty']/n['ranges']:.0f}%, lanes filled {100*n['woken']/max(1,n['lanes']):.0f}%, a pack holds {n['woken']/max(1,n['packs']):.0f}")
    for s in ["gather","test_","take","limit","kernel","keep","carry","blocks","rows","place"]:
        cy=st.median(v.get(s,[0])); tot+=cy
        print(f"   {s:7} {cy/GHz/1e6:7.2f} ms  {cy/GHz/n['tested']:6.2f} ns a tested  {cy/GHz/max(1,n['woken']):6.1f} ns a woken")
    print(f"   sum {tot/GHz/1e6:.1f} ms")
