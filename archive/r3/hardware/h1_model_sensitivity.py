#!/usr/bin/env python3
"""Round 3, agent `hardware`. Re-implements the roofline model of ESpice's tools/gpu_extrapolate.py
(read as text, not imported, not run) on ESpice's recorded 4060 trace, then perturbs it.

Inputs are DATA files, passed as arguments:
  argv[1] = espice-development/docs/performance/gpu-phases.tsv
  argv[2] = espice-development/tools/gpu_devices.json
Run: python3 -I h1_model_sensitivity.py <tsv> <json>

Nothing here is a GPU measurement. Labels: every deck wall and kernel time is ESpice-measured (4060);
every A100/H100 figure is ESpice-model re-run here; sections B-F are arithmetic (argued) on
published numbers opened in this session.
"""
import csv, json, math, sys

TSV, DEV = sys.argv[1], sys.argv[2]
NUM = ("launches", "threads", "block", "warp_inst", "fp64_warp_inst", "gsect", "lsect", "t_ref_us",
       "host_s", "bus_bytes", "copy_s", "cpu_wall", "cuda_wall")
FLOOR = 1e-6

def load():
    decks = {}
    rows = [l for l in open(TSV).read().splitlines() if l.strip() and not l.startswith("#")]
    for r in csv.DictReader(rows, delimiter="\t"):
        for c in NUM:
            r[c] = float(r[c]) if r.get(c) else None
        d = decks.setdefault(r["deck"], {"kernels": []})
        if r["kernel"] == "_deck": d.update(r)
        else: d["kernels"].append(r)
    return decks

def terms(k, g, cpi):
    blocks = max(1.0, k["threads"] / k["block"]); warps = max(1.0, k["threads"] / 32)
    u = math.ceil(blocks / g["sms"]) * g["sms"] / blocks
    l2b = 32 * (k["gsect"] + k["lsect"])
    return {"fp64": k["fp64_warp_inst"] * 64 / g["fp64"] * u, "issue": k["warp_inst"] / g["issue"] * u,
            "mem": l2b / g["l2"], "lat": k["warp_inst"] / warps * cpi / g["f"], "floor": FLOOR}

def bind(t):
    b = max(t, key=t.get); return b, t[b]

def kernel(k, g, ref, cpi):
    m4 = k["t_ref_us"] * 1e-6
    if k["warp_inst"] is None:
        return m4, m4 * max(1.0, ref["f"] / g["f"]), "time-only", "time-only"
    b4, v4 = bind(terms(k, ref, cpi))
    if b4 in ("lat", "floor"):
        return m4, m4 * max(1.0, ref["f"] / g["f"]), b4, b4
    e = v4 / m4
    bg, vg = bind(terms(k, g, cpi))
    opt = max(vg / e, FLOOR)
    return opt, max(opt, vg / (e / 2), vg + max(0.0, m4 - v4)), b4, bg

def predict(d, g, ref, cpi=4.0, host_scale=1.0):
    lat = max(0.0, d["copy_s"] - d["bus_bytes"] / ref["bus"])
    lo = hi = d["host_s"] * host_scale + lat + d["bus_bytes"] / g["bus"]
    for k in d["kernels"]:
        a, b, _, _ = kernel(k, g, ref, cpi)
        lo += a * k["launches"]; hi += b * k["launches"]
    return lo, hi

def verdict(ratio):  # 08-placement: ties inside the 1.3 margin stay on the CPU
    return "GPU" if ratio >= 1.3 else "CPU"

decks = load()
devs = {k: v for k, v in json.load(open(DEV)).items() if not k.startswith("_")}
ref = devs["rtx4060_laptop"]
a100, h100 = devs["a100_80_sxm"], devs["h100_sxm"]

print("=== A. ESpice model re-run and its verdict band (verdict = GPU iff cpu/gpu >= 1.3) ===")
print("deck                  path                     cpu_s  4060x  Amdahl  A100 cons..opt x   band/1.3..*1.3 x   verdicts(cons*1.3,cons,opt,opt/1.3)  flips")
flip_in_model, flip_in_band = [], []
cls = {}
for name, d in sorted(decks.items(), key=lambda x: (x[1]["path"], x[0])):
    lo, hi = predict(d, a100, ref)
    cpu = d["cpu_wall"]
    amd = cpu / d["host_s"]                      # card infinitely fast, zero copies: model-free ceiling
    r = [cpu / (hi * 1.3), cpu / hi, cpu / lo, cpu / (lo / 1.3)]
    v = [verdict(x) for x in r]
    f1 = v[1] != v[2]; f2 = v[0] != v[3]
    if f1: flip_in_model.append(name)
    elif f2: flip_in_band.append(name)
    cls.setdefault(d["path"], []).append((name, r[1], r[2]))
    print("%-21s %-24s %6.2f %5.2f  %6.2f   %5.2f..%-5.2f       %5.2f..%-5.2f       %s  %s" % (
        name, d["path"][:24], cpu, cpu / d["cuda_wall"], amd, r[1], r[2], r[0], r[3], "/".join(v),
        "FLIPS inside opt..cons" if f1 else ("flips inside +-30%" if f2 else "")))
print("verdict ambiguous inside the model's own opt..cons range:", flip_in_model)
print("verdict stable in opt..cons but flips inside the +-30% held-out band:", flip_in_band)
print("class ranges (cons min .. opt max) to compare with the brief:")
for p, xs in sorted(cls.items()):
    print("   %-26s %.2f .. %.2f   (%s)" % (p, min(x[1] for x in xs), max(x[2] for x in xs), ", ".join(x[0] for x in xs)))

print("\n=== A2. Perturbations of the A100 prediction (cons..opt speed-up over the measured CPU wall) ===")
def variant(label, g, cpi=4.0, hs=1.0, names=("tran_1024", "tran_8192", "logic_b4_10k", "sram_b4_10k", "logic_p103_10k", "chain4k", "logic_p103_1k", "op_8192", "hb_2048")):
    out = []
    for n in names:
        lo, hi = predict(decks[n], g, ref, cpi, hs)
        c = decks[n]["cpu_wall"]; out.append("%s %.2f..%.2f" % (n, c / hi, c / lo))
    print("  %-46s %s" % (label, " | ".join(out)))
variant("baseline A100 (CPI 4, L2 4.5 TB/s est.)", a100)
variant("CPI 8 (Volta dependent FP64 latency, Jia 2018)", a100, cpi=8.0)
variant("L2 rate x0.5 (2.25 TB/s)", dict(a100, l2=a100["l2"] * 0.5))
variant("L2 traffic at HBM rate (2.039 TB/s)", dict(a100, l2=a100["dram"]))
variant("host seconds x1.5 (slower cloud host core)", a100, hs=1.5)
variant("host seconds x2.0", a100, hs=2.0)
variant("H100 SXM (L2 6 TB/s est.)", h100)
variant("H100, CPI 8", h100, cpi=8.0)

print("\n=== A3. Which term binds each counted kernel: 4060 -> A100 (launch-weighted seconds on the 4060) ===")
moved = {}
for name, d in decks.items():
    for k in d["kernels"]:
        if k["warp_inst"] is None: continue
        _, _, b4, bg = kernel(k, a100, ref, 4.0)
        moved[(b4, bg)] = moved.get((b4, bg), 0.0) + k["t_ref_us"] * 1e-6 * k["launches"]
tot = sum(moved.values())
for (b4, bg), s in sorted(moved.items(), key=lambda x: -x[1]):
    print("   4060 %-6s -> A100 %-6s  %7.2f s  %4.1f%% of counted kernel time%s" % (b4, bg, s, 100 * s / tot,
          "   <- e fitted on one term, applied to another" if b4 != bg and b4 not in ("lat", "floor") else ""))

print("\n=== B. Free lanes of a batched refactor: W = t_step * pair_rate / (F / S_r)  (argued; ESpice counts) ===")
cards = {  # usable unfused FP64 pairs/s = datasheet FP64 / 4 (pair = mul + sub = 2 flops at half the DFMA figure); HBM bytes/s
    "A100 80 SXM": (9.7e12, 2.039e12, 4.5e12, 40e6), "H100 SXM": (34e12, 3.35e12, 6.0e12, 50e6),
    "H200 SXM": (34e12, 4.8e12, None, None), "B200 (HGX 1000 W)": (37e12, 8.0e12, None, None)}
decks_lu = {"logic_bsim4_10k": (155.7e6, 2959, 13.7e6), "sram_bsim4_10k": (40.06e6, 3617, 6.7e6)}
for card, (fp64, hbm, l2, l2b) in cards.items():
    pipe = fp64 / 4
    print("  %-18s balance point %.2f flop/B (HBM)%s; own-factor lane rate: pipe %.2e, HBM %.2e pairs/s (%.1fx under the pipe)" % (
        card, fp64 / 2 / hbm, (", %.2f (L2 est.)" % (fp64 / 2 / l2)) if l2 else "", pipe, hbm / 8, pipe / (hbm / 8)))
    for dk, (F, Sr, valb) in decks_lu.items():
        for t in (0.85e-6, 1.2e-6):
            per = F / Sr
            wl2 = (" L2-bound W=%5.1f (values fit L2 up to W=%d)" % (t * (l2 / 8) / per, int(l2b // valb))) if l2 else ""
            print("      %-16s t_step %.2f us: pipe-bound W=%6.1f |%s | HBM-bound W=%5.1f" % (dk, t * 1e6, t * pipe / per, wl2, t * (hbm / 8) / per))

print("\n=== C. Roofline of 'one GPU thread is ~120x slower than a CPU core' (argued) ===")
for ipc in (2.0, 3.0, 4.0):
    for simd in (1, 4):
        cpu_rate = 5.0e9 * ipc * simd; gpu_rate = ref["f"] / 4.0
        print("   CPU 5.0 GHz, IPC %.0f, %d lane(s): %5.1f G op/s | 4060 thread at f/CPI = %.2f G op/s -> %5.0fx" % (ipc, simd, cpu_rate / 1e9, gpu_rate / 1e9, cpu_rate / gpu_rate))
print("   same ratio for an A100 thread (1.41 GHz): x%.2f of the 4060's figure; H100 (1.98 GHz): x%.2f" % (ref["f"] / a100["f"], ref["f"] / h100["f"]))

print("\n=== D. One chain step rebuilt from published Volta latencies (Jia et al. 2018, cycles) ===")
L2_HIT, SHARED, DFP, ATOM_G = 193, 19, 8, 36
for barriers, rtrips, divs, bar_cost in ((12, 2, 3, 30), (12, 3, 3, 60), (12, 3, 3, 100)):
    cyc = barriers * bar_cost + rtrips * L2_HIT + divs * 20 * DFP + ATOM_G + 2 * DFP
    print("   %d barriers x %3d + %d L2 round trips x %d + %d divisions x 160 + release 36 + mul/sub 16 = %5d cycles = %.2f us at 2.04 GHz (ESpice fit: 1,730 cycles, 0.85 us)" % (
        barriers, bar_cost, rtrips, L2_HIT, divs, cyc, cyc / 2.04e9 * 1e6))

print("\n=== E. Shared factor, multi-right-hand-side solve: flop per byte (argued) ===")
print("   pull form, no supernode: 2 flops per pair, 8 B of per-lane x per pair, 8/W B of L -> flop/B = 2/(8+8/W)")
for W in (1, 5, 16, 64, 256):
    print("      W=%3d: %.3f flop/B" % (W, 2 / (8 + 8 / W)))
print("   supernode panel r rows x m columns against m x W right-hand sides: 2rmW / (8 (rm + mW + 2rW))")
for r in (97, 186):
    for W in (16, 64):
        print("      r=%3d W=%2d: " % (r, W) + "  ".join("m=%d: %.2f" % (m, 2 * r * m * W / (8 * (r * m + m * W + 2 * r * W))) for m in (1, 2, 5, 9, 16, 32)))
print("   balance points to exceed: A100 1.08 (L2 est.) / 2.38 (HBM); H100 5.07 (HBM); H200 3.54; B200 2.31")

print("\n=== F. Device-LU admission bar from the chain model (argued): break-even F for S_r = 3,000 ===")
fixed, a, b, solves = 1.4e-3, 0.847e-6, 50e-12, 4.8e-3
for card, bb, aa in (("4060 (measured fit)", b, a), ("A100 today (b -> 0.41 ps, chain x1.0..1.45)", 0.41e-12, a * 1.2), ("A100 after G2+G7 (LU call 2 ms flat, model)", 0.41e-12, None)):
    for ns, thr in ((0.4e-9, 1.0), (0.8e-9, 1.0), (0.4e-9, 3.5), (0.8e-9, 3.5)):
        host = ns / thr
        dev_fixed = (fixed + aa * 3000 + solves) if aa else 2.0e-3
        Fstar = dev_fixed / (host - bb) if host > bb else float("inf")
        print("   %-44s host %.1f ns/pair at %.1fx threads: break-even F = %6.1f M pairs" % (card, ns * 1e9, thr, Fstar / 1e6))

print("\n=== G. B6 (time lanes) and G9/B2 lanes re-priced with memory-bound lane cost (argued) ===")
print("   batched call = chain + W*c*F*p ; single call = chain + F*1.78 ps ; p = 1.78 ps (L2 est.) .. 3.92 ps (HBM) on an A100, t_step 1.2 us")
for dk, (F, Sr, valb) in decks_lu.items():
    chain = 1.2e-6 * Sr; single = chain + F * 1.78e-12
    for W, c, tag in ((64, 1.0, "64 real lanes (G9, B2 per-lane cell factor of this size)"), ({"logic_bsim4_10k": 55, "sram_bsim4_10k": 263}[dk], 2.0, "B6 window, complex")):
        lo = (chain + W * c * F * 1.78e-12) / single; hi = (chain + W * c * F * 3.92e-12) / single
        line = "   %-16s W=%3d c=%.0f %-46s batched call = %.1f..%.1f x one call (free-lane assumption: %.1f)" % (dk, W, c, tag, lo, hi, c if c > 1 else 1.0)
        if c > 1:
            sp = []
            for case, g, k in (("linear", 3, 1.3), ("mild", 15, 4.0), ("cut-off", 319, 4.4)):
                sp.append("%s %.1f..%.1fx (was %.1fx)" % (case, W * k / (g * hi), W * k / (g * lo), W * k / (g * c)))
            line += " | B6: " + ", ".join(sp)
        print(line)
print("   dense-equivalent trunk: logic ~ order 780 (4.9 MB per lane), sram ~ order 490 (1.9 MB): A100 L2 (40 MB) holds the trunk of W <= %d and %d lanes" % (40e6 // (780 * 780 * 8), 40e6 // (490 * 490 * 8)))
