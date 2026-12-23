import re, os
KB="/home/claude/work/cc-kb/docs/research"; REPO="/home/claude/work/cc-kb"
FILES={ # key: (path from docs/research, label)
"r5eval":("sources/r5/evaluation/REPORT.md","r5 evaluation"),"r5check":("sources/r5/check/REPORT.md","r5 check"),
"r5run":("sources/r5/runtime/REPORT.md","r5 runtime"),"r5loop":("sources/r5/audit-loops/REPORT.md","r5 loop audit"),
"r5modal":("sources/r5/modal-batch/REPORT.md","r5 real-core batch"),"r5small":("sources/r5/small/REPORT.md","r5 small"),
"r5time":("sources/r5/timeloop/REPORT.md","r5 timeloop"),"r5lin":("sources/r5/audit-linear/REPORT.md","r5 linear audit"),
"r5solver":("sources/r5/solver/REPORT.md","r5 solver"),"r4models":("sources/r4/models/REPORT.md","r4 models"),
"r4delta":("sources/r4/models/DELTA.md","r4 models delta"),"r4audit":("sources/lead/round4-AUDIT.md","r4 audit"),
"r3audit":("sources/lead/round3-AUDIT.md","r3 audit"),"r3cross":("sources/r3/crossfield/REPORT.md","r3 crossfield"),
"r3tool":("sources/r3/toolchain/REPORT.md","r3 toolchain"),"r3pre":("sources/r3/prelayout/REPORT.md","r3 prelayout"),
"r4hw":("sources/r4/hardware2/REPORT.md","r4 hardware2"),
"r1":("sources/lead/RESEARCH-challengers.md","r1"),"r2":("sources/lead/RESEARCH-challengers-v2.md","r2"),
"brief":("sources/lead/circuit-core-build-prompt.md","build brief"),"fid":("sources/lead/FIDELITY.md","fidelity audit"),
"plan":("sources/lead/PLAN.md","PLAN"),"es01":("sources/espice/01-hot-path.md","ESpice 01"),"es04":("sources/espice/04-levers-cpu.md","ESpice 04"),
"es09":("sources/espice/09-after-the-levers.md","ESpice 09"),"es12":("sources/espice/12-math-and-contract.md","ESpice 12"),
"es17":("sources/espice/17-self-heating.md","ESpice 17"),
"mc":("../../research/multicore/REPORT.md","multicore"),"spend":("../../research/multicore/SPEND.md","multicore spend"),
"bott":("../../research/bottlenecks/REPORT.md","bottlenecks"),"dev":("../DEVICE_INTERFACE.md","device interface"),
"dec":("../DECISIONS.md","DECISIONS"),"bench":("../BENCH.md","BENCH")}
def slug(h):
    h=re.sub(r"`|\*","",h.strip()); h=re.sub(r"\[([^\]]*)\]\([^)]*\)",r"\1",h)
    return re.sub(r"[^\w\- ]","",h.lower()).replace(" ","-")
HEADS={}
def heads(k):
    if k not in HEADS:
        t=open(os.path.normpath(f"{KB}/{FILES[k][0]}")).read(); t=re.sub(r"```.*?```","",t,flags=re.S)
        HEADS[k]=re.findall(r"^#+ (.*)$",t,flags=re.M)
    return HEADS[k]
def link(k,want,up=""):
    """want: a prefix of the heading, or '' for the file."""
    p,label=FILES[k]
    if not want: return f"[{label}]({up}{p})"
    want=want.replace("`","")
    got=[h for h in heads(k) if re.sub(r"`|\*","",h).startswith(want)]
    if not got: raise SystemExit(f"no heading {want!r} in {k}: {heads(k)}")
    short=want if len(want)<34 else want[:32].rsplit(" ",1)[0]+"…"
    return f"[{label}, {short}]({up}{p}#{slug(got[0])})"
def fill(t,up=""):
    """{{key|heading}} becomes a link."""
    return re.sub(r"\{\{(\w+)(?:\|([^}]*))?\}\}",lambda m:link(m[1],m[2] or "",up),t)
