import re,subprocess
fs=[f for f in subprocess.run(["git","diff","--name-only","--diff-filter=U"],capture_output=True,text=True).stdout.split() if f.endswith(".md")]
for f in fs:
    t=open(f).read()
    def r(m):
        a,b=m.group(1),m.group(2)
        dated=[p for p in re.split(r"\n\n+",b.strip("\n")) if p.startswith("**2026-12-22, campaign") and p not in a]
        if not dated: how="ours"; out=a
        elif not re.search(r"^#",a,re.M): how="both"; out=a.rstrip("\n")+"\n\n"+"\n\n".join(dated)+"\n"
        elif len(re.findall(r"^###",a,re.M))==1 and a.startswith("###"):
            how="ours heading, both paragraphs"; out=a.rstrip("\n")+"\n\n"+"\n\n".join(dated)+"\n"
        else: how="LOOK"; out=m.group(0)
        print(f.split("/")[-1],how); return out
    t=re.sub(r"<<<<<<< [^\n]*\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n",r,t,flags=re.S); open(f,"w").write(t)
