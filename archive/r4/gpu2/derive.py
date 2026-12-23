#!/usr/bin/env python3
"""Derived quantities from raw/*.log (lane gpu2). Run: python3 -I derive.py"""
import json, re, statistics as st
import numpy as np

def rows(p):
    return [json.loads(l) for l in open(p) if l.startswith('{')]
R = {k: rows('raw/%s.log' % k) for k in ('a100_1', 'a100_2', 'a100_3', 'a100_4', 'a100_5', 'h100_1')}
pts = {}
for d in R['a100_1']:
    if d.get('deck', '').startswith('lane_tran') and isinstance(d.get('wall'), dict):
        n = int(d['deck'].split('_')[-1]); pts[n] = (st.median(d['wall']['cuda']), st.median(d['wall']['cpu']))
N = np.array(sorted(pts), dtype=float); cu = np.array([pts[int(n)][0] for n in N]); cp = np.array([pts[int(n)][1] for n in N])
A = np.vstack([np.ones_like(N), N]).T
(f, m) = np.linalg.lstsq(A, cu, rcond=None)[0]; (f2, c) = np.linalg.lstsq(A, cp, rcond=None)[0]
print('A100 lanes (first container): cuda = %.3f s + %.4f ms/pt ; cpu = %.3f s + %.4f ms/pt' % (f, m * 1e3, f2, c * 1e3))
print('  crossover N (ratio 1): %.0f ; with 1.3 margin: %.0f' % ((f - f2) / (c - m), (1.3 * f - f2) / (c - 1.3 * m)))
print('  ratios', {int(n): round(pts[int(n)][1] / pts[int(n)][0], 2) for n in N})
for k in R:
    for d in R[k]:
        if 'phases' in d and d['deck'].startswith(('lane_tran', 'sramlane')):
            ticks = None
            for x in d['lines']:
                mm = re.search(r'(\d+) lanes, (\d+) rounds, (\d+) Newton ticks.*newton=([\d.]+)', x)
                if mm and int(mm.group(2)) > 1: lanes, ticks, newton = int(mm.group(1)), int(mm.group(3)), float(mm.group(4))
                mm = re.search(r'direct tick ms eval=([\d.]+) assemble=([\d.]+) lu=([\d.]+) gates=([\d.]+) state=([\d.]+)', x)
                if mm and ticks and float(mm.group(1)) > 100:
                    ev, asm, lu, ga, stt = map(float, mm.groups())
                    print('%s %-16s lanes %5d ticks %d per tick ms: eval %.3f lu %.3f gates %.3f state %.3f asm %.3f | newton %.0f ms' % (k, d['deck'], lanes, ticks, ev / ticks, lu / ticks, ga / ticks, stt / ticks, asm / ticks, newton))
F1k = 783240
for w, lu, t in ((4, 28059.0, 215), (16, 39805.5, 216), (64, 43076.4, 216)):
    print('sramlane1k W=%d: lu per tick %.1f ms; per lane %.2f ms; per pair-lane %.2f ns; per pair of one lane chain %.3f us' % (w, lu / t, lu / t / w, lu / t / w / F1k * 1e6, lu / t / F1k * 1e3))
print('sram10k chain step (refactor/3617): A100', [round(x / 3617, 2) for x in (7178.2, 7419.9)], 'H100', [round(x / 3617, 2) for x in (5676.8, 5882.2)], '4060 (ESpice)', round(5065.868 / 3617, 2))
print('prechain10k: refactor per L-chain col', [round(x / 4988, 3) for x in (1019.9, 1285.1)], 'solves per chain step', [round(x / (4988 + 5202), 3) for x in (5048.3, 5442.6)])
