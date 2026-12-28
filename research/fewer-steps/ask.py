"""What two iterations a step would save at most, and what an rms error asked for costs with the longest step alone, times 1, 2 or 4: python3 ask.py <front.jsonl>"""
import json, sys, collections
sys.path.insert(0, "."); import front, shares
R = front.rows_of(sys.argv[1])
names = "logic_1k logic_10k logic_10k_awake tran_chain_1k clocktree logic_1k_rc mesh_600 tran_post_2k sram_1k sampler_1k ring_1k digital_pll drawn_10k asap7_500 ecl_chain_1k soi_ring".split()
print(f"{'circuit':17}{'it/step':>8}{'step+other':>11}{'evaluate':>9}{'two a step saves at most':>26}{'without the evaluations':>25}")
out = {}
for n in names:
    s = shares.loop_shares(n)[1]; c = R[n]["m1"]["counts"]; i = c[2] / (c[0] + c[1]); rest = s["step"] + s["other"]
    out[n] = {"shares": s, "iterations": i}
    print(f"{n:17}{i:8.2f}{rest:11.0%}{s['evaluate']:9.0%}{(1 - 2 / i) * (1 - rest):26.0%}{(1 - 2 / i) * (1 - rest - s['evaluate']):25.0%}", flush=True)
print("\nasap7_500 by the longest step:", {m: (R["asap7_500"][m]["counts"], round(R["asap7_500"][m]["counts"][2] / sum(R["asap7_500"][m]["counts"][:2]), 2), round(R["asap7_500"][m]["work"] / R["asap7_500"]["m1"]["work"], 2), round(R["asap7_500"][m]["errors"]["line"][0], 4)) for m in ("m4", "m2", "m1", "m0.5", "m0.25")})
print("\nthe longest step alone, times 1, 2 or 4, the cheapest run that keeps an rms error asked for in both readings")
import math
OUT = {"crystal_oscillator", "load_switch", "charge_pump", "lc_vco", "colpitts"}
for e in (.01, .005, .001):
    of = collections.defaultdict(list); moved = 0; count = 0
    for n, d in R.items():
        if n in OUT: continue
        fits = [d[m]["work"] / d["m1"]["work"] for m in ("m1", "m2", "m4") if max(d[m]["errors"][r][0] for r in ("own", "line")) <= e]
        if max(d["m1"]["errors"][r][0] for r in ("own", "line")) > e: fits = [1.]
        of[d["m1"]["kind"]].append(min(fits)); moved += min(fits) < .97; count += 1
    k = {a: math.exp(sum(map(math.log, v)) / len(v)) for a, v in of.items()}
    print(f"{e:g}: {math.exp(sum(map(math.log, k.values())) / len(k)):.2f} of today's work, {moved} of {count} circuits gain; " + ", ".join(f"{a} {v:.2f}" for a, v in k.items()))
