from lib import *
T="10-device-evaluation.md"; U="11-cpu-architecture.md"
m="machine: 12-planner-scheduler-and-tests.md"; n="machine: 13-against-ngspice.md"; p="machine: 14-references-and-patents.md"
s1="solve: 01-cost-model.md"; s3="solve: 03-operating-point-and-newton.md"; s4="solve: 04-transient-and-time.md"; s5="solve: 05-other-analyses.md"
l6="linear: 06-linear-solver.md"; l7="linear: 07-large-and-post-layout.md"; g8="gpu: 08-gpu.md"; g9="gpu: 09-toolchain-and-precision.md"
no="not relevant: "
C={
"es01":["title, no result",f"facts used in ids es-ParEval, es-C4, last-iterate; the loop itself: {s4}",
 f"per row: factor every iterate, bitwise factor skip, replay by column, subtree lanes: {l6}; iteration 1 never accepted, publish x_k: last-iterate and {s3}; limiter memory: es-limitreads; step control: {s4}; SIMD axis is the derivative: es-SoA; AoS rows: lay-soa; latency bypass: es-C4; ParEval: es-ParEval; 8 lanes: es-cap8; card round trip, FP64 gate: {g8}"],
"es12":["title, no result","summary of the levers: es12-M1 to es12-M8, es-N5, es-lane-eval, es12-M6",no+"sources and method","parent heading",
 f"es12-branchless, es12-M5, r5-rcp-share; {T}#where-the-time-went (superseded by r5 evaluation's profile of the same function)","r5-eval-K5, es12-M5","es12-sliced, r5-rcp-share, r4-evalQ","r5-rcp-share, r5-eval-K5 (site counts)","parent heading",
 "es12-M4, es12-G1","es12-hoist, r5-F2, es12-softplus","es-N5, es12-basis, r5-rcp-share","es12-small, es12-M1, r5-rcp-share","es-lane-eval, es-SoA, r4-M2, r5-W11","pointer to M7: V8",f"es12-M6; {g8}","parent heading",
 "es12-M1","r5-rcp-share","r5-rcp-share","es12-M4","es12-M5","es12-M6","V8, V5, es-limitreads, es12-sliced, r4-M1, r5-F2","es12-M8",
 "es12-branchless, es12-inline, es12-softplus, r5-eval-reverse, es12-hoist, es-N5, es-SoA","parent heading","es12-G1, es12-M4, es12-M5, es12-M8","es12-G1, es12-M4, es12-M5, es12-M8 (measured, supersedes the estimates)","V8, es12-M1, r5-rcp-share, es12-M6, es12-sliced, es12-M5, es12-hoist, es-limitreads, r4-M2","es12-M1, r3-P3, r5-rcp-share, es12-M6, es-SoA, es-lane-eval",
 "mostly superseded by r4 models 4.4 (counts) and r5 evaluation; PSP103 exponents: es12-M1; `ddx` the only pin: r4-M2"],
"es17":["title, no result","SH-diode, SH-vdmos, SH-bjt","parent heading","SH-diode, SH-limit","SH-vdmos","SH-bjt",no+"lists models out of scope","SH-diode (wiring in ESpice; no numeric test existed there)","SH-limit",
 f"SH-diode; card eligibility: {g8}","parent heading","SH-diode",no+"ESpice's build file",no+"ESpice's front end; the condition itself is in SH-diode",no+"ESpice's tests",no+"ESpice's documentation","SH-diode (14 tests; T1 named as the cheapest)","SH-limit, SH-diode","SH-limit, SH-diode, SH-vdmos"],
"r4models":["title, no result",f"r3-P3, r4-M2, r5-W11, r4-evalQ, r3-P2; {T}#what-we-measured",g9,g9,"parent heading","r3-P3 (PSP103 superseded by the r4 audit)","r4-width8, r5-W11, r4-M2","r5-W11, V14","r5-rcp-share, r5-eval-K5","r4-evalQ (PSP103 superseded by the r4 audit)","r3-P2, r4-M1, V8, r5-F2","r4-M1, r4-M2, r5-rcp-share (its M3)","r5-eval-PSP, r5-eval-K6 (foundry cards still open)",no+"list of files",no+"list of sources"],
"r4delta":["title, no result","r4-evalQ, r3-P3, r4-M2, r5-W11, r5-rcp-share (PSP103 numbers superseded by the r4 audit)","r3-P3, r3-P2","r4-M1, r4-M2, r5-rcp-share","r3-P2","V8, r5-W11","r3-P3, r3-P2; toolchain: "+g9,"r5-eval-PSP, r5-eval-K6, r4-width8"],
"r5run":["title and short answer: r5-run-R1; DC pattern and sweeps: "+s3,"parent heading: method; "+s1,"r5-run-R1, r5-run-R6; "+s1,f"r5-run-R1; {s1} (upper bounds, superseded by the r5 check section 8)",
 f"R1 r5-run-R1; R2 r5-run-R2; R3 r5-run-R3; R4, R5, R7, R16 {s3}; R6 r5-run-R6; R8 mem-pages; R9 r5-run-R9; R10 r5-run-R10; R11 pf-cross, mem-pack; R12 r5-run-R12; R13 r5-run-R13; R14 r5-run-R14; R15 r5-run-R15",
 "r5-hybrid, r5-place, r5-run-R9, r5-jump, mem-pages, mem-arena, r5-run-R3, mem-pack, pf-cross",f"r5-run-R1, r5-run-R6, mem-pages; R4, R5, R7: {s3}","superseded by r5 modal-batch: r5-run-R1, r5-run-R9, r5-run-R10","r5-run-R1 (load imbalance: r5-run-R13)",no+"list of files"],
"r5eval":["title and answer: r5-eval-K1","r5-eval-K1, r5-eval-K3, r5-eval-K4, r5-eval-limit, r5-eval-every, r5-eval-const, es12-hoist, r5-eval-PSP","r5-eval-K1 to K6, r5-eval-flags, r5-eval-GaC, r5-W11, r5-eval-const, r5-eval-reverse, r5-eval-rcp, r3-P3, r5-eval-f32, r5-eval-freeze, r1-tables, r5-MCAST",f"r5-eval-K1 to K5, W7, r5-check-oracle; {T}#what-to-do",f"superseded by the r5 check, section 8; {n}","r5-eval-K6, r5-eval-PSP; Zen 4 time settled by r5 modal-batch: r5-eval-K1"],
"r5loop":["title, no result",f"bugs 1 and 2 (even shooting steps, cancelled rows): {s5}, {m}; bug 3: r5-F1","r5-F1, r5-F2, r5-rotate, r5-F5, mem-wave",f"shares: {T}#what-we-measured; r5-eval-limit; other analyses: {s5}",f"per function: r5-eval-K1 (1, 2, 5), r5-F2 (3), r5-F1 (4), pf-read (6), bott-4 and r5-run-R3 (7), fid-W2 (8), r5-F5 (9 to 11), W7 (13), mem-arena (14, 15), r5-F8 (17), r5-F7 (21); rows 12, 16, 18 to 20: {m}",
 "pf-stage, lay-tiles, pf-read, mem-latency","F1 r5-F1; F2 r5-F2; F3 mem-pages, mem-arena; F4 r5-F4; F5 r5-F5; F6 r5-run-R2, fid-W2; F7 r5-F7; F8 r5-F8; F9 r5-eval-K5","mem-arena, mem-align, mem-wave, r4-numa","gate","r5-F1 (Zen 4 unproven)"],
"r5modal":["title, no result","r5-place, r5-run-R14",f"K1 and K5 r5-run-R9; K2 r5-run-R1, r5-run-R6; K3 r5-run-R10; K4 mem-pack, pf-cross; S6 r5-S6; S2, S5: {l6}; R4 r5-pipe and {s4}; kernel r5-eval-K1","adm-awake, r5-run-R1, r4-bwcap, r4-width8","r5-run-R1, r5-run-R6, r5-run-R10, mem-pack, r5-pipe, r5-S6",no+"spending"],
"r5check":["title, no result",f"1, 2, 3, 7: {l6}; 4 r5-check-NaN; 5 adm-awake; 6 {s3}",l6,s3,s3,f"{l6}; {s3}","r5-eval-K1, r5-check-NaN, r5-check-oracle, r5-check-denormal, r5-eval-limit",f"r5-pending, r5-R1, r5-S2, r5-run-R13, r5-pipe, adm-awake; S1 with partial refactor: {l6}; R2: {s3}",f"{n}; r5-F5",f"r5-run-R1; rest {l6}, {s3}","r5-R1, r4-width8"],
"mc":["title, no result",f"{n}; {U}#what-we-measured","r5-place; "+n,no+"how it was built and run: "+n,f"r5-run-R2, r5-run-R3, fid-W2; tables: {n}",n,f"{n}; machine file: {m}","r5-F7, r5-run-R9; "+U+"#what-we-measured",f"es-cap8; {m}",f"{n}; r5-run-R1 (W1)",no+"how to rerun: "+n],
"spend":[no+"spending ledger"]*4,
"dev":["title, no result","V1, V2","parent heading","V1, V2, V4","V5, V7, V8, V10, V11, V18, V21, V22, r4-M1, es-limitreads","r3-T2, V4, V5","r4-evalQ, es-ParEval; card entries: "+g8,"V2, V8, r3-P2, lay-soa","V10, V11, dev-digital",
 "V1 V1; V2 and V3 V2; V4 V4; V5 V5; V6 r4-M2; V7 V7; V8 V8; V9 r4-M1; V10 V10; V11 to V13 V11; V14 V14; V15 no result; V16 V1; V17 and V19 V17; V18 V18; V20 r5-rcp-share","dev-JVP, dev-dfdp, V18, r1-A7, r2-B8, r1-A3, V11, V21","V2, V17, r5-eval-PSP (models that do not map)"],
"r1":["title and platform facts: "+g8,no+"reading guide","parent heading","A1 "+l7,"A2 "+l7,"A3 r1-A3","A4 "+s5,"A5 "+s5,"A6 "+s5,"A7 r1-A7; "+s3,"A8 "+s4,f"A9 V10; {s4}","A10 "+s4,"A11 "+s5,"A12 "+s4,"A13 es-ParEval, bott-4","A14 "+s4,f"superseded by the r3 audit 5.1 and the brief 2.5; {s1}",f"hook 8 V11, dev-JVP, dev-dfdp, r1-A3, r1-A7; hook 9 V10; others: {l6}, {s4}, {s5}, {m}",f"tables: r1-tables; f32 pairs: {g9}; others: {s4}, {s5}, {l7}",no+"experiments",p],
"r2":["title, no result",g8,"parent heading","A1 "+l7,"A2 "+l7,"A3 r1-A3; B8 r2-B8","A4 "+s5,"A5 "+s5,"A6 "+s5,"A7 r1-A7","A8 "+s4,"A9 "+s4,"A10 "+s4,f"A11, A12, A14: {s4}, {s5}; A13 es-ParEval",g8,"parent heading","B1 "+l7,"B2 "+l7,"B3 "+g9,"B4 "+s5,"B5 "+s4,"B6 "+s4,"B7 "+l7,"B8 r2-B8",g9,g9,f"{g9}; device row: r1-A3, r5-eval-f32",g9,f"{s1}; the pre-layout bound (11,382 flops an evaluation) is superseded by r5-eval-K1's 1,592 operations","superseded by the r3 audit 5.1",f"hook 10 r2-B8; others: {l6}, {s4}, {s5}, {m}",no+"experiments",p],
"r3audit":["title, no result","parent heading",no+"rerun verdicts: "+m,f"rows 1, 2 r3-P2; others by lane: {l7}, {s4}, {g9}",g9,"parent heading",l7,l7,f"{g8}; eight threads: es-cap8",m,g9,f"r3-P3; {l7}, {s5}",s5,f"{l7}, {g9}",p,f"P1 to P3: r3-P1, r3-P2, r3-P3; others by lane: {m}","parent heading",f"{s1}; r3-P1, r3-P2",f"6 r3-P1, r3-P2; others: {l7}, {s3}, {s4}, {s5}, {m}",f"X10 is under dead; T2 r3-T2; T1 {g8}; A3 r1-A3; A7 r1-A7; B8 r2-B8; P3 r3-P3; others: {l6}, {l7}, {s4}, {s5}",f"tables r1-tables; equality saturation r3-X10; A7 on MOS r1-A7; others: {l7}, {s3}, {s4}, {s5}",f"{g9}; {m}",f"2 r3-P3; 6 r3-P2; 13 V7, V8, V11; others: {m}"],
"r4audit":["title, no result","r3-P3, r4-evalQ (PSP103 corrected); others by lane: "+m,g8,p,f"`models` 1 to 3: r5-W11, r4-width8; others: {l7}, {s4}, {g8}",f"r3-P3; {l7}, {g8}",f"6 ng-bypass; 10 to 12 r4-M2, r5-W11, r3-P3, r4-evalQ; 21 r3-P2; 27 r3-P3; 31 r4-width8; 33 lay-soa; 34 r4-M1, r4-M2, V14; others: {g8}, {g9}, {l7}, {s3}, {s4}, {s5}, {m}","1 r3-P3, r4-evalQ; others: "+m,"r5-eval-PSP, r5-eval-K6; others: "+g8],
"brief":["title, no result",m,"parent heading",m,"solve: 02-formulations.md",f"bypass es-C4, ng-bypass; threads es-cap8, es-ParEval; `exp` share r5-eval-K5; closed list: {s3}, {l6}, {l7}; the rest: {g8}, {s4}",g9,"r4-M2, r5-W11, r3-P3, r4-evalQ, V8, V10, dev-digital",
 f"6 r3-P1, r3-P2; hooks P3 r3-P3, A7 r1-A7, B8 r2-B8, A3 r1-A3, T2 r3-T2, T1 and K4 {g8}; dead: r3-X10, r1-tables, r4-width8; others: {s1}, {l7}, {s3}, {s4}, {s5}, {g9}",g8,f"{g9}; width r4-width8; solve: 02-formulations.md","parent heading",m,"lay-soa, r3-P2; classes: "+l7,"r5-eval-K1, r5-run-R3, es-ParEval; launches: "+g8,"V1, V2, V7, V8, V10, V11, r4-M1, r4-M2, V14, dev-JVP, dev-dfdp, r2-B8, r1-A3, r1-A7, bott-4",m,l6,s4,m,m,f"gate; {m}",m,m,f"2 r3-P3; 11 r3-P1; 12 r3-P2, V7; others: {m}",m],
"plan":["title: status and the owner's order of 2026-12-22 (architecture before optimisation): "+T+"#where-it-lives-in-the-code",f"O-BA r5-patent-replay; interface rule V22; bytes and properties {U}#the-five-properties-and-how-each-is-proved; O-TI {s4}; O-NV {l6}",n,f"assertion r5-F1; gate gate; `sens` r5-F8; others: {s4}, {s5}, {m}","1A r5-eval-K1; 1B r5-run-R1, r5-run-R2, r5-run-R9, adm-awake; 1C r5-R1, r5-kink","r5-S2, r5-S3, r5-F2, r5-rotate, r5-F5, r5-F4, mem-arena, mem-pages, mem-align, pf-stage",s3,l6,f"flicker V18; device parameters dev-dfdp; others: {s5}, {g8}","mem-lines, mem-stream, gate",f"sorting r5-W11; tree-parallel r5-run-R12; prefetch pf-read, pf-solver, pf-cross; padding r5-run-R10; pipelining r5-pipe; teams r5-S6; tables r1-tables; f32 r5-eval-f32; last iteration last-iterate; others: {l6}, {s4}"],
"fid":["title, no result",f"rows 2 V21; 7 r5-F2; 21 r3-P2, r3-P1; 22 V22; 10 V18; 11 dev-dfdp; 29 r5-run-R2, r5-run-R9; 34 r4-M1, r4-M2, V14, V22; 35 fid-W11, r5-eval-K1; others: {l6}, {l7}, {s3}, {s4}, {s5}, {m}",f"superseded by the r5 check section 8; W1 r5-run-R1; {n}",f"W1 r5-run-R1, r5-run-R2; W2 fid-W2; W7 W7; W9 r5-F5; W10 r5-run-R3; W11 fid-W11, r5-W11, V21; W0, W3 to W6, W8, W12 to W14: {l6}, {l7}, {s3}, {s5}, {m}","fid-W11; others: "+m],
}
import csv
ids={l.split("\t")[0] for l in open(f"{KB}/ideas-device.tsv")}
out=[]
for k,v in C.items():
    h=heads(k)
    if k=="spend": v=v[:len(h)]
    assert len(h)==len(v),(k,len(h),len(v),[ (a[:40],b[:40]) for a,b in zip(h,v)])
    path=FILES[k][0]
    path=os.path.relpath(os.path.normpath(f"{KB}/{path}"),REPO)
    for a,b in zip(h,v): out.append((path,re.sub(r"\s+"," ",a),b))
open(f"{KB}/coverage-device.tsv","w").write("source\tsection\twhere\n"+"".join("\t".join(r)+"\n" for r in out))
print(len(out))
# every id-shaped token exists
known=ids
pat=re.compile(r"\b(?:r[1-5]-[\w-]+|es\d*-[\w-]+|mem-\w+|pf-\w+|lay-\w+|SH-\w+|fid-W\d+|bott-\d|dev-\w+|adm-awake)\b")
for _,a,b in out:
    for t in pat.findall(b):
        if t not in known: print("unknown id",t,"|",b[:80])
for f in ("10-device-evaluation.md","11-cpu-architecture.md","lessons-device.md"):
    for t in set(pat.findall(re.sub(r"\]\([^)]*\)","]",open(f"{KB}/{f}").read()))):
        if t not in known: print("unknown in",f,t)
import glob
for f in glob.glob(f"{KB}/verdicts/1[01]?-*.md"):
    for t in set(pat.findall(re.sub(r"\]\([^)]*\)","]",open(f).read()))):
        if t not in known: print("unknown in",os.path.basename(f),t)
