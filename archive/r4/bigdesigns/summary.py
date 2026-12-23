"""Join the per-design JSON outputs into the tables of REPORT.md. Run: python3 -I summary.py"""
import json, os, glob
HERE = os.path.dirname(os.path.abspath(__file__))
ORDER = ['spare_logic_block', 'gpio_control_block', 'digital_pll', 'caravel_clocking', 'mgmt_protect', 'housekeeping', 'RAM128', 'RAM256', 'mgmt_core_wrapper', 'caravel_core']
J = lambda f: json.load(open(f)) if os.path.exists(f) else None
rng = lambda v, f='{:.1f}': '-' if not v else (f.format(min(v)) if min(v) == max(v) else f.format(min(v)) + ' to ' + f.format(max(v)))
print('| Design | n | MOS | cells: tristate/latch/flop | F (ND) | F/n | (F+S)/nnz(A) | F/nnz(L+U) | ND/AMD F | depth cols | sn levels | widest | F share >=256 | B1 fill ratio | N2 fill ratio |')
print('|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|')
S = {}
for d in ORDER:
    s = J(f'{HERE}/out_{d}_2e+11_struct.json')
    if not s: continue
    S[d] = s; st = s['stats']; nd = st['full|ND']; amd = st['full|AMD']; b = s['best']; bf = st[f'full|{b["full"]}']; cm = s['cellmix']
    print(f'| {d} | {s["n"]:,} | {s["counts"]["MOS"]:,} | {cm["tristate"]:.2f}/{cm["latch"]:.2f}/{cm["flop"]:.2f} | {nd["F"]:.2e} | {nd["F"]/s["n"]:,.0f} | {(bf["F"]+bf["S"])/s["nnz"]:,.0f} | {nd["F"]/nd["S"]:.0f} | {nd["F"]/amd["F"]:.2f} | {nd["depth"]:,} | {nd["sdepth"]:,} | {nd["wmax"]:,} | {nd["share"]["256"]:.2f} | '
          f'{st["B1 cell block|"+b["L"]]["F"]/bf["F"]:.3f} | {st["N2 cell block|"+b["n2"]]["F"]/bf["F"]:.3f} |')
print('\n| Design | sn levels (fundamental) | B=16: levels, extra | B=64 | B=256 | N3 blocks, largest, share of unknowns in blocks >16, block levels |')
print('|---|---|---|---|---|---|')
for d, s in S.items():
    r = {(x['leafN'], x['B']): x for x in s['relax']}; ow = s['oneway']
    f = lambda B: f'{r[(0,B)]["levels"]}, +{100*r[(0,B)]["extra"]:.0f}%'
    print(f'| {d} | {r[(0,1)]["levels"]} | {f(16)} | {f(64)} | {f(256)} | {ow["nblocks"]:,}, {ow["largest"]}, {ow["in_big"]:.2f}, {ow["levels"]} |')
print('\n| Design | draws | N3 its to 1e-10 | N3 gain | N3 draws <=40 its | N2 its | N2 gain | N2 draws <=30 its and >=2x | B1 its | B1 gain | power rate of T^-1 E | Miller L>1 devices % |')
print('|---|---|---|---|---|---|---|---|---|---|---|---|')
tot = {}
for d in S:
    k = J(f'{HERE}/out_{d}_2e+11_kry.json') or []; m = {x['draw']: x for x in (J(f'{HERE}/out_{d}_n3x.json') or []) if x['alpha'] == 2e11}
    def col(key):
        its = [x[key]['g10'] for x in k if key in x]; gain = [x[key]['gain'] for x in k if key in x]; return its, gain
    i3, g3 = col('N3'); i2, g2 = col('N2'); i1, g1 = col('B1')
    ok3 = sum(1 for a in i3 if a <= 40); ok2 = sum(1 for a, g in zip(i2, g2) if a <= 30 and g >= 2)
    fi = lambda v: '-' if not v else (str(min(v)) + ' to ' + ('fail' if max(v) >= 999 else str(max(v))) if min(v) != max(v) else str(min(v)))
    print(f'| {d} | {len(k)} | {fi(i3)} | {rng(g3)} | {ok3}/{len(i3)} | {fi(i2)} | {rng(g2)} | {ok2}/{len(i2)} | {fi(i1)} | {rng(g1)} | {rng([x["pow3"] for x in k], "{:.2g}")} | {rng([100*x["L"]["f_gt1"] for x in m.values()], "{:.2f}")} |')
print('\n| Design | draw | N3: largest block, its, gain, growth rate | N3i (G2): its, gain, growth rate | F_bd N3 -> N3i |')
print('|---|---|---|---|---|')
for d in S:
    for x in (J(f'{HERE}/out_{d}_n3x.json') or []):
        a, b = x['N3'], x['N3i']; f = lambda r: ('fail' if r['g10'] >= 999 else str(r['g10'])) + f", {r['gain']:.1f}x, {r['rate']:.3g}"
        print(f"| {d} | D{x['draw']} | {a['largest']:,}, {f(a)} | {f(b)} | {a['F']:.2e} -> {b['F']:.2e} |")
print('\nStep-size points (draw 0):')
for d in S:
    for a in ('2e+12', '2e+09'):
        for x in (J(f'{HERE}/out_{d}_{a}_kry.json') or []):
            print(f'  {d} alpha={a}: N3 {x["N3"]["g10"]} its {x["N3"]["gain"]:.1f}x' + (f' | N2 {x["N2"]["g10"]} its {x["N2"]["gain"]:.1f}x' if 'N2' in x else '') + f' | power rate {x["pow3"]:.2g}')
