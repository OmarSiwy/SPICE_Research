import re
print("static const struct{const char*name;int N,n,nnz,pairs,nz,W,steps,rounds,lanes;double evals;} CASES[]={")
for c in "sampler_100 logic_100 sram_100 ring_100 sampler_1k logic_1k sram_1k ring_1k".split():
    for w in (1,4,8,16):
        t=open(f"log/{c}.{w}.txt").read(); g=lambda k:re.search(k+r" ([\d.]+)",t)[1]
        print(f'  {{"{c}",{g("dev")},{g("unk")},{g("nnzA")},{g("pairs")},{g("lunz")},{w},{int(g("acc"))-1},{g("rounds")},{g("lanes")},{g("evals/dev")}}},')
print("};")
