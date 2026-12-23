"""Every relative link of my files points at a file, and every anchor at a heading."""
import re,os,glob,sys
from lib import slug,KB
bad=0; n=0
fs=glob.glob(f"{KB}/verdicts/1[01]*.md")+glob.glob(f"{KB}/1[01]-*.md")+[f"{KB}/ideas-device.tsv",f"{KB}/coverage-device.tsv",f"{KB}/lessons-device.md"]
H={}
for f in fs:
    if not os.path.exists(f): print("missing",f); continue
    for m in re.finditer(r"\]\(([^)\s]+)\)",open(f).read()):
        u=m[1]
        if u.startswith("http"): continue
        n+=1
        p,_,a=u.partition("#"); q=os.path.normpath(os.path.join(os.path.dirname(f),p)) if p else f
        if not os.path.exists(q): print(os.path.basename(f),"no file",u); bad+=1; continue
        if a:
            if q not in H:
                t=re.sub(r"```.*?```","",open(q).read(),flags=re.S); H[q]={slug(h) for h in re.findall(r"^#+ (.*)$",t,flags=re.M)}
            if a not in H[q]: print(os.path.basename(f),"no anchor",u); bad+=1
print(n,"links",bad,"bad"); sys.exit(bad>0)
