import subprocess,sys
# rows.py <file>: three-way merge of a TSV by its first column, field by field; prints what both sides changed
f=sys.argv[1]
def show(n): return subprocess.run(["git","show",f":{n}:{f}"],capture_output=True,text=True,check=True).stdout.rstrip("\n").split("\n")
def table(L): return L[0],{l.split("\t")[0]:l.split("\t") for l in L[1:]},[l.split("\t")[0] for l in L[1:]]
(hb,B,_),(ho,O,oo),(ht,T,to)=[table(show(n)) for n in (1,2,3)]
assert hb==ho==ht,"headers differ"
out=[ho];head=ho.split("\t");left=0
order=oo+[k for k in to if k not in O]
for k in order:
    b,o,t=B.get(k),O.get(k),T.get(k)
    if o is None or t is None:
        keep=o or t
        if b is not None and keep!=b: print("deleted on one side, changed on other:",k)
        if b is None or keep!=b: out.append("\t".join(keep))
        continue
    if o==t or t==b: out.append("\t".join(o)); continue
    if o==b: out.append("\t".join(t)); continue
    r=[]
    for i,(x,y) in enumerate(zip(o,t)):
        z=b[i] if b else None
        if x==y or y==z: r.append(x)
        elif x==z: r.append(y)
        else: r.append(x); left+=1; print(f"BOTH {k}.{head[i]}\n   ours   {x[:400]}\n   theirs {y[:400]}")
    out.append("\t".join(r))
open(f,"w").write("\n".join(out)+"\n"); print(f,"both changed:",left)
