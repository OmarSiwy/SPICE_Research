import re,sys
from lib import *
from d10a import E as A; from d10b import E as B; from d10c import E as C; from d11a import E as T; from d11b import E as M
kern=["r5-eval-K1","es12-branchless","r5-MCAST","r5-eval-K2","r5-eval-K3","r5-eval-K4","r5-eval-K5","r5-eval-K6","r5-eval-flags","r5-eval-every","r5-eval-const","r5-eval-GaC","r5-check-NaN","r5-check-oracle","r5-check-denormal","r5-eval-PSP","r4-width8","es12-basis","es-N5","es12-hoist","r5-eval-reverse","r5-eval-limit"]
by={e[0]:e for e in A}
A1=[by[k] for k in kern]; A2=[e for e in A if e[0] not in kern]
out=[("10a-device-evaluation-kernels","Verdicts: compiling the model","Straight-line kernels: what they fix, fold, eliminate and guard.","10-device-evaluation.md",A1),
("10b-device-evaluation-math","Verdicts: the arithmetic inside a model","Divides, transcendentals, rewrites, tables, precision, and the older ways to put transistors in lanes.","10-device-evaluation.md",A2),
("10c-device-evaluation-less","Verdicts: evaluating less, staging less","Replay and bypass, acceptance, values-only, root staging.","10-device-evaluation.md",B),
("10d-device-contract","Verdicts: the device contract, missing physics, self-heating","What a device declares, and what was asked of VerA.","10-device-evaluation.md",C),
("11a-cpu-threads","Verdicts: threads, barriers, ownership","How work reaches the cores.","11-cpu-architecture.md",T),
("11b-cpu-memory","Verdicts: layout, cache, memory, the gate","Where bytes live and which are fetched.","11-cpu-architecture.md",M)]
PRICES="Prices today: a BSIM4 evaluation 76 to 87 ns (prototype and VerA fork; 80.5 on Zen 4), a barrier 0.90 µs at 16 workers (real cores). Earlier verdicts often used 900 ns and 20 µs. `OPEN: re-judge` marks a discard those prices may undo. \"Argued here\" marks arithmetic of this file, not of a source."
one=lambda s:re.sub(r"\s+"," ",s).strip()
def cut(s,n):
    s=one(s); parts=re.split(r"(?<=[.])\s+(?=[A-Z`0-9])",s); r=""
    for p in parts:
        if r and len(r)+len(p)>n: break
        r=(r+" "+p).strip()
    return r
rows=[]; ids=set()
for f,title,intro,topic,E in out:
    t=f"# {title}\n\n{intro} Topic: [{topic}](../{topic}). Ledger: [ideas-device.tsv](../ideas-device.tsv).\n\n{PRICES}\n"
    for i,name,v,st,short,what,why,ass,les,reo,ev,fac,best,code in E:
        assert i not in ids,i; ids.add(i)
        assert v in("TAKEN","DISCARDED","OPEN")
        head=f"{i} {name}: {v}"
        w=what.strip()
        t+=f"\n### {head}\n\n- **What it is.** {short[0].upper()+short[1:]}. {w}\n- **Reasoning.** {why.strip()}\n"
        t+=f"- **What it assumed.** {'Nothing the new prices touch.' if ass.strip()=='None.' else ass.strip()}\n"
        if les.strip()!="None.": t+=f"- **Lesson.** {les.strip()}\n"
        t+=f"- **What would improve or reopen it.** {'Nothing known.' if reo.strip()=='None.' else reo.strip()}\n"
        t+=f"- **Evidence.** {ev.strip()}.\n- **Best number.** {best if best and best!='none' else 'none'}. **Where:** {code}.\n"
        rows.append([i,name,short,st,cut(why.replace("`OPEN: re-judge.`","Re-judge.").replace("`OPEN: re-judge`","Re-judge"),330),fac,best or "none",cut(reo,260) if reo.strip()!="None." else "none known",one(ev).split("; example")[0].split("; code")[0],f"{code}; verdict {v}: [verdicts/{f}.md](verdicts/{f}.md#{slug(head)})"])
    t=fill(t,"../").replace("{E}","../").replace("\n\nIt was priced","\n\n  It was priced")
    # keep paragraphs inside the list item
    t=re.sub(r"\n\n(?!- |#|  |$)(?=[A-Z`(])",lambda m:"\n\n  ",t) if False else t
    lines=t.split("\n"); res=[]; inlist=False
    for l in lines:
        if l.startswith("- **"): inlist=True
        elif l.startswith("#"): inlist=False
        elif inlist and l.strip() and not l.startswith("  "): l="  "+l
        res.append(l)
    t="\n".join(res)
    open(f"{KB}/verdicts/{f}.md","w").write(t); print(f,len(t.split()),len(E))
with open(f"{KB}/ideas-device.tsv","w") as h:
    h.write("id\tname\twhat\tstatus\tevidence\tfactor\tbest_number\treopen_or_kill\tsource\tcode_or_plan\n")
    for r in rows:
        r=[fill(one(x)).replace("{E}","") for x in r]; assert all("\t" not in x for x in r); h.write("\t".join(r)+"\n")
print(len(rows)); import collections; print(collections.Counter(r[3] for r in rows))
