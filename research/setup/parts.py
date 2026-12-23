import re,statistics as st,sys
cur=None;d={};runs={};order={}
stack=[]
for l in open(sys.argv[1]):
    w=l.split()
    if l.startswith("case "): cur=w[1]; seq={}; continue
    m=re.search(r"part (\d+) (.*) (\d+)$",l.strip())
    if m:
        k=(m[2],seq.setdefault(m[2],0)); seq[m[2]]+=1
        d.setdefault(cur,{}).setdefault((int(m[1]),)+k,[]).append(int(m[3])/1e6)
        order.setdefault(cur,[]); 
        if (int(m[1]),)+k not in order[cur]: order[cur].append((int(m[1]),)+k)
    if l.startswith("run "): runs.setdefault(cur,[]).append(int(w[1])/1e6)
for c in d:
    print(f"== {c}: run {st.median(runs[c]):.1f} ms")
    for k in reversed(order[c]): print(f"  {'  '*k[0]}{k[1]}{'' if k[2]==0 else ' #'+str(k[2]+1)}: {st.median(d[c][k]):.2f}")
